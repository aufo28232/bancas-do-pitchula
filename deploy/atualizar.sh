#!/usr/bin/env bash
# Atualiza o site na VPS com a versão mais nova do GitHub (D-087).
#   bash deploy/atualizar.sh
# Com o Supabase na VPS (D-094), também atualiza os serviços dele e aplica as
# migrations novas do banco ANTES de subir o app novo.
set -euo pipefail
cd "$(dirname "$0")/.."
git pull --ff-only
if [ -s /etc/bancas/supabase.env ]; then
  echo "== Supabase da VPS"
  bash deploy/supabase/sb.sh up -d --remove-orphans
  source deploy/supabase/comum.sh
  esperar "banco" 180 esta_saudavel db
  esperar "tempo real" 300 realtime_pronto
  bash deploy/supabase/aplicar-migrations.sh
fi
echo "== Site"
docker compose -f deploy/docker-compose.yml up -d --build
docker image prune -f >/dev/null
docker compose -f deploy/docker-compose.yml ps
