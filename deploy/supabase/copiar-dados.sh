#!/usr/bin/env bash
# RODA DENTRO DO CONTAINER DO BANCO (chamado por migrar-da-nuvem.sh, não rode direto).
# Copia da nuvem para a VPS: todas as tabelas do schema app e, do auth, as contas
# (users), identidades e fatores de MFA. Lê da entrada: 1ª linha = conexão da nuvem
# (sem senha), 2ª linha = senha. Não imprime nenhum dado, só nomes e contagens.
set -euo pipefail
IFS= read -r CONEXAO
IFS= read -r SENHA_NUVEM
D=/tmp/migracao
rm -rf "$D"; mkdir -m 700 "$D"
trap 'rm -rf "$D"' EXIT

nuvem() { PGPASSWORD="$SENHA_NUVEM" psql "$CONEXAO" -v ON_ERROR_STOP=1 -X -q "$@"; }
vps()   { psql -h localhost -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -X -q "$@"; }

COLUNAS="select c.table_schema || '.' || c.table_name, c.column_name, c.is_generated
  from information_schema.columns c
  join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
 where t.table_type = 'BASE TABLE'
   and (c.table_schema = 'app' or (c.table_schema = 'auth' and c.table_name in ('users', 'identities', 'mfa_factors')))
 order by 1, c.ordinal_position"

echo "  conferindo a estrutura (nuvem x VPS)"
nuvem -tA -F '|' -c "$COLUNAS" > "$D/col_nuvem"
vps   -tA -F '|' -c "$COLUNAS" > "$D/col_vps"
[ -s "$D/col_nuvem" ] || { echo "Erro: não consegui ler as tabelas da nuvem."; exit 1; }

# No schema app as colunas têm de ser IGUAIS (o banco da VPS nasce das mesmas migrations).
grep '^app\.' "$D/col_nuvem" | cut -d'|' -f1,2 | sort > "$D/app_nuvem"
grep '^app\.' "$D/col_vps"   | cut -d'|' -f1,2 | sort > "$D/app_vps"
if ! diff -q "$D/app_nuvem" "$D/app_vps" >/dev/null; then
  echo "Erro: as tabelas do site diferem entre a nuvem e a VPS (colunas abaixo; < nuvem, > VPS):"
  diff "$D/app_nuvem" "$D/app_vps" | grep '^[<>]' | head -40 || true
  exit 1
fi

# Lista de tabelas e colunas a copiar: as da VPS, sem colunas geradas, que existem na nuvem
# (no auth, versões diferentes do GoTrue podem ter colunas a mais ou a menos).
cut -d'|' -f1,2 "$D/col_nuvem" | sort -u > "$D/existe_nuvem"
awk -F'|' -v lista="$D/existe_nuvem" '
  BEGIN { while ((getline l < lista) > 0) ok[l] = 1 }
  $3 == "NEVER" && ok[$1 "|" $2] { cols[$1] = (cols[$1] == "" ? "" : cols[$1] ",") "\"" $2 "\""; if (!($1 in ordem)) { ordem[$1] = ++n; nome[n] = $1 } }
  END { for (i = 1; i <= n; i++) print nome[i] "|" cols[nome[i]] }
' "$D/col_vps" > "$D/tabelas"
for t in auth.users auth.identities auth.mfa_factors; do
  grep -q "^$t|" "$D/tabelas" || { echo "Erro: tabela $t não encontrada."; exit 1; }
done

echo "  lendo os dados da nuvem (uma fotografia só, consistente)"
{
  echo "begin isolation level repeatable read read only;"
  while IFS='|' read -r tabela cols; do
    echo "\\copy (select $cols from $tabela) to '$D/$tabela.copy'"
  done < "$D/tabelas"
  printf '\\copy ('
  sep=""
  while IFS='|' read -r tabela _; do
    printf "%sselect '%s', count(*) from %s" "$sep" "$tabela" "$tabela"
    sep=" union all "
  done < "$D/tabelas"
  echo ") to '$D/contagem_nuvem'"
  echo "commit;"
} > "$D/exportar.sql"
nuvem -f "$D/exportar.sql"

echo "  gravando na VPS (tudo ou nada)"
{
  echo "begin;"
  # Gatilhos e chaves estrangeiras desligados só nesta transação: os dados já
  # vêm validados da nuvem e os números (pedidos, auditoria) são mantidos.
  echo "set local session_replication_role = replica;"
  # O site começa limpo; no auth, apaga tudo do GoTrue da VPS menos o controle de versão dele.
  vps -tA -c "select format('delete from %I.%I;', schemaname, tablename) from pg_tables
               where schemaname = 'app' or (schemaname = 'auth' and tablename <> 'schema_migrations')"
  while IFS='|' read -r tabela cols; do
    echo "\\copy $tabela ($cols) from '$D/$tabela.copy'"
  done < "$D/tabelas"
  # Sequências (ids automáticos) continuam depois do maior número copiado.
  cat <<'SQL'
select format('select setval(%L, coalesce((select max(%I) from %I.%I), 0) + 1, false);',
              pg_get_serial_sequence(format('%I.%I', c.table_schema, c.table_name), c.column_name),
              c.column_name, c.table_schema, c.table_name)
  from information_schema.columns c
 where c.table_schema = 'app'
   and pg_get_serial_sequence(format('%I.%I', c.table_schema, c.table_name), c.column_name) is not null
\gexec
SQL
  echo "commit;"
} > "$D/importar.sql"
vps -f "$D/importar.sql" > /dev/null

echo "  conferindo as contagens"
{
  printf 'copy ('
  sep=""
  while IFS='|' read -r tabela _; do
    printf "%sselect '%s', count(*) from %s" "$sep" "$tabela" "$tabela"
    sep=" union all "
  done < "$D/tabelas"
  echo ") to stdout;"
} > "$D/contar.sql"
vps -f "$D/contar.sql" | sort > "$D/contagem_vps"
sort "$D/contagem_nuvem" > "$D/contagem_nuvem.ord"
if ! diff -q "$D/contagem_nuvem.ord" "$D/contagem_vps" >/dev/null; then
  echo "Erro: contagens diferentes (< nuvem, > VPS):"
  diff "$D/contagem_nuvem.ord" "$D/contagem_vps" | grep '^[<>]' || true
  exit 1
fi
awk -F'\t' '{ printf "    %-28s %s\n", $1, $2 }' "$D/contagem_vps"
echo "  dados copiados e conferidos."
