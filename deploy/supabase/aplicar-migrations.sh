#!/usr/bin/env bash
# Aplica no Supabase da VPS as migrations de supabase/migrations que ainda não
# rodaram (D-094). Cada arquivo roda numa transação só: se der erro, nada daquele
# arquivo fica pela metade e o script para. O registro fica em
# supabase_migrations.schema_migrations (a mesma tabela que o Supabase usa).
#   bash deploy/supabase/aplicar-migrations.sh
set -euo pipefail
source "$(dirname "$0")/comum.sh"

psql_pg -c "create schema if not exists supabase_migrations;
            create table if not exists supabase_migrations.schema_migrations (version text primary key, statements text[], name text);"

aplicadas="$(psql_pg -tA -c "select version from supabase_migrations.schema_migrations")"
novas=0
for arquivo in "$RAIZ"/supabase/migrations/*.sql; do
  base="$(basename "$arquivo" .sql)"
  versao="${base%%_*}"
  nome="${base#*_}"
  [[ "$versao" =~ ^[0-9]{14}$ ]] || { echo "Erro: nome de migration inesperado: $base"; exit 1; }
  if grep -qx "$versao" <<<"$aplicadas"; then continue; fi
  echo "  → $base"
  {
    cat "$arquivo"
    printf '\n;\ninsert into supabase_migrations.schema_migrations (version, name) values (%s, %s);\n' "'$versao'" "'$nome'"
  } | psql_pg -1 -f -
  novas=$((novas + 1))
done
if [ "$novas" -eq 0 ]; then echo "• Banco em dia: nenhuma migration nova."; else echo "• $novas migration(s) aplicada(s)."; fi
