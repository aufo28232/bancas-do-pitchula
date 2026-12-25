#!/usr/bin/env bash
# Volta o site para o Supabase da NUVEM (D-094), usando a cópia do bancas.env
# guardada na migração. Leva ~1 minuto. ATENÇÃO: o que foi criado no site
# DEPOIS da migração (pedidos, mensagens, bancas) fica só na VPS.
#   bash deploy/supabase/voltar-para-nuvem.sh
set -euo pipefail
source "$(dirname "$0")/comum.sh"
BACKUP_ENV="${ENV_APP}.nuvem"
[ -s "$BACKUP_ENV" ] || { echo "Erro: não achei $BACKUP_ENV (a migração não foi feita por este kit)."; exit 1; }
read -rp "Voltar o site para o Supabase da nuvem? Digite VOLTAR: " ok
[ "$ok" = "VOLTAR" ] || { echo "Cancelado."; exit 1; }
cp -p "$ENV_APP" "${ENV_APP}.vps"
chmod 600 "${ENV_APP}.vps"
cp -p "$BACKUP_ENV" "$ENV_APP"
docker compose -f "$RAIZ/deploy/docker-compose.yml" up -d --force-recreate app
echo "Pronto: o site voltou para a nuvem. (A configuração da VPS ficou em ${ENV_APP}.vps.)"
