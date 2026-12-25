#!/usr/bin/env bash
# Instala o Supabase na VPS, VAZIO e ao lado do atual (D-094). O site continua
# usando o Supabase da nuvem até você rodar migrar-da-nuvem.sh.
#   cd /opt/bancas && bash deploy/supabase/instalar-supabase.sh
# Pode rodar de novo: não apaga dados nem troca chaves que já existem.
set -euo pipefail
source "$(dirname "$0")/comum.sh"

echo "== 1/7 Conferindo a VPS"
command -v docker >/dev/null || { echo "Erro: Docker não encontrado."; exit 1; }
docker network inspect bancas_interna >/dev/null 2>&1 || {
  echo "Erro: a rede do site (bancas_interna) não existe. Suba o site antes: bash deploy/instalar.sh"; exit 1; }
livre_mb="$(df -Pm /var/lib | awk 'NR==2 {print $4}')"
[ "${livre_mb:-0}" -ge 5000 ] || { echo "Erro: menos de 5 GB livres em disco."; exit 1; }

echo "== 2/7 Chaves"
bash "$AQUI_SB/gerar-chaves.sh"
dados="$(ler_env "$ENV_SB" SUPABASE_DADOS)"
mkdir -p "$dados/db" "$dados/storage"
chmod 700 "$dados"

echo "== 3/7 Baixando as imagens e subindo os serviços (a primeira vez leva alguns minutos)"
sb pull -q
sb up -d

echo "== 4/7 Esperando cada serviço ficar pronto"
esperar "banco" 180 esta_saudavel db
esperar "login (auth)" 240 esta_saudavel auth
esperar "arquivos (storage)" 240 esta_saudavel storage
esperar "tempo real" 300 realtime_pronto
esperar "gateway" 120 esta_saudavel api-gw

echo "== 5/7 Tempo real: só canais privados e limites para fila cheia"
# Mesma regra do painel da nuvem ("Allow public access" desligado). Os limites
# padrão (200 conexões) são os do plano grátis; aqui o limite é a própria VPS.
psql_admin <<'SQL'
do $$
declare
  ajustes text[] := '{}';
  par text[];
begin
  foreach par slice 1 in array array[
    ['private_only', 'true'],
    ['max_concurrent_users', '5000'],
    ['max_events_per_second', '2000'],
    ['max_joins_per_second', '500'],
    ['max_channels_per_client', '100']
  ] loop
    if exists (select 1 from information_schema.columns
               where table_schema = '_realtime' and table_name = 'tenants' and column_name = par[1]) then
      ajustes := ajustes || format('%I = %s', par[1], par[2]);
    end if;
  end loop;
  if not ('private_only = true' = any (ajustes)) then
    raise exception 'esta versão do Realtime não tem private_only';
  end if;
  execute format('update _realtime.tenants set %s where external_id = %L', array_to_string(ajustes, ', '), 'realtime-dev');
end;
$$;
SQL
# A partir daqui o Realtime lê o tenant do banco (não recria a cada reinício).
gravar_env "$ENV_SB" REALTIME_SEED false
sb up -d realtime
esperar "tempo real (de novo)" 180 realtime_pronto
consulta_verdadeira "select private_only from _realtime.tenants where external_id = 'realtime-dev'" \
  || { echo "Erro: o tempo real não ficou só com canais privados."; exit 1; }

echo "== 6/7 Estrutura do banco (migrations do repositório)"
bash "$AQUI_SB/aplicar-migrations.sh"
rest_pronto() { sb exec -T rest postgrest --ready; }
esperar "API (rest) carregar a estrutura nova" 180 rest_pronto
consulta_verdadeira "select exists (select 1 from storage.buckets where id = 'comprovantes' and not public)" \
  || { echo "Erro: o bucket privado 'comprovantes' não foi criado."; exit 1; }

# Vault: endereço e segredo da limpeza (comprovantes e contas anônimas vencidas).
segredo="$(ler_env "$ENV_APP" LIMPEZA_SECRET)"
if [ "${#segredo}" -lt 32 ]; then
  segredo="$(openssl rand -hex 32)"
  gravar_env "$ENV_APP" LIMPEZA_SECRET "$segredo"
  echo "• LIMPEZA_SECRET criado em $ENV_APP (vale quando o site reiniciar)."
fi
site="$(ler_env "$ENV_SB" SITE_URL)"
url_limpeza="${site%/}/api/interno/limpeza"
psql_pg -o /dev/null <<SQL
select vault.create_secret(\$v\$${url_limpeza}\$v\$, 'limpeza_url') where not exists (select 1 from vault.secrets where name = 'limpeza_url');
select vault.update_secret(id, \$v\$${url_limpeza}\$v\$) from vault.secrets where name = 'limpeza_url';
select vault.create_secret(\$v\$${segredo}\$v\$, 'limpeza_segredo') where not exists (select 1 from vault.secrets where name = 'limpeza_segredo');
select vault.update_secret(id, \$v\$${segredo}\$v\$) from vault.secrets where name = 'limpeza_segredo';
SQL
echo "• Vault: limpeza_url e limpeza_segredo gravados."
unset segredo

echo "== 7/7 Teste rápido pelo gateway e backup diário"
bash "$AQUI_SB/testar.sh"
if [ -z "${SEM_CRON:-}" ] && [ -d /etc/cron.d ]; then
  printf '17 4 * * * root bash %s/backup.sh >> /var/log/bancas-backup.log 2>&1\n' "$AQUI_SB" > /etc/cron.d/bancas-backup
  chmod 644 /etc/cron.d/bancas-backup
  echo "• Backup diário agendado (04:17, guarda 14 dias em /var/backups/bancas)."
fi

cat <<FIM

Pronto: o Supabase da VPS está no ar, VAZIO, e o site ainda usa o da nuvem.
Próximo passo (num dia sem live): bash deploy/supabase/migrar-da-nuvem.sh
FIM
