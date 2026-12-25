#!/usr/bin/env bash
# Passa o site do Supabase da NUVEM para o Supabase da VPS (D-094).
# Faça num dia SEM live: o site fica fora do ar por alguns minutos.
#   cd /opt/bancas && bash deploy/supabase/migrar-da-nuvem.sh
# Pede a senha do banco da nuvem (não aparece na tela). Para voltar atrás:
#   bash deploy/supabase/voltar-para-nuvem.sh
set -euo pipefail
source "$(dirname "$0")/comum.sh"
COMPOSE_APP=(docker compose -f "$RAIZ/deploy/docker-compose.yml")
BACKUP_ENV="${ENV_APP}.nuvem"

echo "== 1/6 Conferências antes de mexer em qualquer coisa"
[ -s "$ENV_SB" ] || { echo "Erro: rode antes bash deploy/supabase/instalar-supabase.sh"; exit 1; }
if [ -n "$(ler_env "$ENV_APP" SUPABASE_URL_INTERNA)" ]; then
  echo "Erro: o site JÁ usa o Supabase da VPS. Nada a fazer."; exit 1
fi
url_nuvem="$(ler_env "$ENV_APP" SUPABASE_URL)"
ref="${url_nuvem#https://}"; ref="${ref%%.*}"
[[ "$url_nuvem" =~ ^https://[a-z0-9]+\.supabase\.co/?$ ]] || { echo "Erro: SUPABASE_URL atual não parece ser da nuvem do Supabase."; exit 1; }
publico="$(ler_env "$ENV_SB" SUPABASE_PUBLIC_URL)"
anon_vps="$(ler_env "$ENV_SB" ANON_KEY)"

bash "$AQUI_SB/testar.sh" >/dev/null || { echo "Erro: o Supabase da VPS não passou no teste (rode bash deploy/supabase/testar.sh)."; exit 1; }
echo "  Supabase da VPS: ok"
# O navegador precisa de api.<domínio> (tempo real e comprovantes): a rota do túnel tem de existir.
codigo="$(curl -sS -o /dev/null -w '%{http_code}' -m 20 -H "apikey: $anon_vps" "$publico/auth/v1/health" || true)"
[ "$codigo" = "200" ] || { echo "Erro: $publico não respondeu (HTTP $codigo). Crie a rota no túnel da Cloudflare antes (passo a passo)."; exit 1; }
echo "  $publico: ok"
pedidos_vps="$(psql_admin -tA -c "select count(*) from app.orders" | tr -d '[:space:]')"
if [ "$pedidos_vps" != "0" ] && [ "${FORCAR:-}" != "1" ]; then
  echo "Erro: o banco da VPS já tem $pedidos_vps pedido(s). Se quer mesmo SUBSTITUIR pelos da nuvem: FORCAR=1 bash $0"; exit 1
fi

conexao="host=${NUVEM_POOLER:-aws-0-us-east-1.pooler.supabase.com} port=5432 user=postgres.${ref} dbname=postgres sslmode=require connect_timeout=15"
echo
read -rsp "Senha do banco da NUVEM (Supabase > Project Settings > Database; não aparece ao digitar): " senha_nuvem
echo
[ -n "$senha_nuvem" ] || { echo "Erro: senha vazia."; exit 1; }
abertas="$(printf '%s\n%s\n' "$conexao" "$senha_nuvem" | sb exec -T db bash -c '
  IFS= read -r c; IFS= read -r s
  PGPASSWORD="$s" psql "$c" -X -tA -v ON_ERROR_STOP=1 -c "select count(*) from app.bancas where status <> '\''encerrada'\''"' 2>/dev/null || echo erro)"
abertas="$(tr -d '[:space:]' <<<"$abertas")"
[ "$abertas" != "erro" ] || { echo "Erro: não consegui entrar no banco da nuvem (senha ou endereço)."; exit 1; }
if [ "$abertas" != "0" ]; then
  echo "Erro: há $abertas banca(s) não encerrada(s) na nuvem. Encerre todas no painel e rode de novo."; exit 1
fi
echo "  nuvem: ok, nenhuma banca aberta"
echo
echo "O site vai sair do ar agora por alguns minutos (cópia dos dados e troca)."
read -rp "Digite MIGRAR para continuar: " ok
[ "$ok" = "MIGRAR" ] || { echo "Cancelado. Nada foi alterado."; exit 1; }

echo "== 2/6 Parando o site (nada novo entra na nuvem durante a cópia)"
"${COMPOSE_APP[@]}" stop app

voltar_site() { echo "!! Algo falhou: religando o site no Supabase da NUVEM (nada foi trocado)."; "${COMPOSE_APP[@]}" up -d app; }
trap voltar_site ERR

echo "== 3/6 Copiando os dados"
printf '%s\n%s\n' "$conexao" "$senha_nuvem" | sb exec -T db bash -c "$(cat "$AQUI_SB/copiar-dados.sh")"

echo "  comprovantes ainda em uso"
lista="$(psql_admin -tA -c "select storage_path from app.order_attachments order by 1")"
if [ -n "$lista" ]; then
  NUVEM_URL="$url_nuvem" NUVEM_KEY="$(ler_env "$ENV_APP" SUPABASE_SERVICE_ROLE_KEY)" \
  VPS_KEY="$(ler_env "$ENV_SB" SERVICE_ROLE_KEY)" \
    bash -c 'printf "%s\n" "$0" | docker run --rm -i --network bancas_interna -e NUVEM_URL -e NUVEM_KEY -e VPS_KEY \
      -e VPS_URL=http://supabase-gw:8000 -v "$1:/tmp/copiar-arquivos.mjs:ro" --entrypoint node \
      "${BANCAS_IMAGEM:-bancas:latest}" /tmp/copiar-arquivos.mjs' "$lista" "$AQUI_SB/copiar-arquivos.mjs"
else
  echo "    nenhum (os de bancas encerradas já foram para a fila de exclusão)"
fi
unset senha_nuvem

echo "== 4/6 Trocando o site para o Supabase da VPS"
[ -f "$BACKUP_ENV" ] || { cp -p "$ENV_APP" "$BACKUP_ENV"; chmod 600 "$BACKUP_ENV"; }
gravar_env "$ENV_APP" SUPABASE_URL "$publico"
gravar_env "$ENV_APP" SUPABASE_URL_INTERNA "http://supabase-gw:8000"
gravar_env "$ENV_APP" SUPABASE_ANON_KEY "$anon_vps"
gravar_env "$ENV_APP" SUPABASE_SERVICE_ROLE_KEY "$(ler_env "$ENV_SB" SERVICE_ROLE_KEY)"
trap - ERR
"${COMPOSE_APP[@]}" up -d --force-recreate app

echo "== 5/6 Esperando o site responder"
site_ok() { "${COMPOSE_APP[@]}" exec -T app node -e "fetch('http://127.0.0.1:3000/privacidade').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"; }
esperar "site" 120 site_ok || { echo "O site não respondeu. Para voltar: bash deploy/supabase/voltar-para-nuvem.sh"; exit 1; }

echo "== 6/6 Limpeza automática (pg_cron -> site)"
psql_pg -c "select app.chamar_limpeza()" >/dev/null
sleep 15
status_limpeza="$(psql_admin -tA -c "select coalesce(status_code::text, 'sem resposta') from net._http_response order by id desc limit 1" | tr -d '[:space:]')"
if [ "$status_limpeza" = "200" ]; then echo "  limpeza: ok"; else echo "  AVISO: a limpeza respondeu '$status_limpeza' (o site funciona; me mande isso)."; fi

cat <<FIM

Pronto: o site agora usa o Supabase da VPS.
Teste: entrar no painel (senha + código do app), criar uma banca de teste,
fazer um pedido pelo celular, pagar/recusar, conferir o chat e o comprovante.
Se algo estiver errado:  bash deploy/supabase/voltar-para-nuvem.sh
(O projeto da nuvem fica intacto; não apague por 2 semanas.)
FIM
