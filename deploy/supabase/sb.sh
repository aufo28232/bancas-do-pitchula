#!/usr/bin/env bash
# Atalho para o docker compose do Supabase da VPS (D-094). Exemplos:
#   bash deploy/supabase/sb.sh ps
#   bash deploy/supabase/sb.sh logs --tail 100 auth
set -euo pipefail
source "$(dirname "$0")/comum.sh"
sb "$@"
