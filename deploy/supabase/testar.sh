#!/usr/bin/env bash
# Teste rápido do Supabase da VPS (D-094): auth, rest, storage e tempo real pelo gateway.
#   bash deploy/supabase/testar.sh
# Roda dentro da rede do site, com o Node da imagem do app. As chaves vão por
# variável de ambiente (docker run -e NOME sem valor), nunca pela linha de comando.
set -euo pipefail
source "$(dirname "$0")/comum.sh"

ANON_KEY="$(ler_env "$ENV_SB" ANON_KEY)"
SERVICE_ROLE_KEY="$(ler_env "$ENV_SB" SERVICE_ROLE_KEY)"
export ANON_KEY SERVICE_ROLE_KEY

if [ -n "${SUPABASE_TESTE_URL:-}" ]; then
  # CI: gateway publicado em 127.0.0.1.
  GW="$SUPABASE_TESTE_URL" node "$AQUI_SB/testar.mjs"
else
  imagem="${BANCAS_IMAGEM:-bancas:latest}"
  docker image inspect "$imagem" >/dev/null 2>&1 || { echo "Erro: imagem $imagem não encontrada (suba o site antes)."; exit 1; }
  docker run --rm --network bancas_interna -e GW=http://supabase-gw:8000 -e ANON_KEY -e SERVICE_ROLE_KEY \
    -v "$AQUI_SB/testar.mjs:/tmp/testar.mjs:ro" --entrypoint node "$imagem" /tmp/testar.mjs
fi
