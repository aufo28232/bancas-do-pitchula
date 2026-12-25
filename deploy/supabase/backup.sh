#!/usr/bin/env bash
# Backup diário do Supabase da VPS (D-094): banco inteiro (pg_dump, formato
# custom, dá para restaurar só uma parte) + arquivos do Storage. Guarda 14 dias
# em /var/backups/bancas (só root lê). Agendado por instalar-supabase.sh às 04:17.
#   bash deploy/supabase/backup.sh
set -euo pipefail
source "$(dirname "$0")/comum.sh"
DESTINO="${BACKUP_DESTINO:-/var/backups/bancas}"
DIAS="${BACKUP_DIAS:-14}"
umask 077
mkdir -p "$DESTINO"
chmod 700 "$DESTINO"
quando="$(date +%Y-%m-%d_%H%M)"
dados="$(ler_env "$ENV_SB" SUPABASE_DADOS)"

sb exec -T db pg_dump -h localhost -U supabase_admin -d postgres -Fc -Z 6 > "$DESTINO/banco_$quando.dump.tmp"
mv "$DESTINO/banco_$quando.dump.tmp" "$DESTINO/banco_$quando.dump"
tar -C "$dados" -czf "$DESTINO/arquivos_$quando.tar.gz.tmp" storage
mv "$DESTINO/arquivos_$quando.tar.gz.tmp" "$DESTINO/arquivos_$quando.tar.gz"
find "$DESTINO" -maxdepth 1 -type f \( -name 'banco_*' -o -name 'arquivos_*' \) -mtime +"$DIAS" -delete
echo "$(date -Is) backup ok: $(du -h "$DESTINO/banco_$quando.dump" | cut -f1) banco, $(du -h "$DESTINO/arquivos_$quando.tar.gz" | cut -f1) arquivos"
