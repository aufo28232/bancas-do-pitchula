#!/usr/bin/env bash
# Gera /etc/bancas/supabase.env com chaves NOVAS para o Supabase da VPS (D-094).
# Nada é impresso na tela. Se o arquivo já existe, não mexe (rodar de novo é seguro).
#   bash deploy/supabase/gerar-chaves.sh
# Variáveis opcionais: SITE_URL, SUPABASE_PUBLIC_URL, CAPTCHA_SECRET, SUPABASE_DADOS.
set -euo pipefail
source "$(dirname "$0")/comum.sh"
umask 077

if [ -s "$ENV_SB" ]; then
  echo "• $ENV_SB já existe: mantendo as chaves atuais."
  exit 0
fi
command -v openssl >/dev/null || { echo "Erro: precisa do openssl."; exit 1; }

site="${SITE_URL:-$(ler_env "$ENV_APP" SITE_URL)}"
site="${site%/}"
[ -n "$site" ] || { echo "Erro: SITE_URL não encontrado em $ENV_APP."; exit 1; }
publico="${SUPABASE_PUBLIC_URL:-}"
if [ -z "$publico" ]; then
  host="${site#*://}"
  publico="https://api.${host%%/*}"
fi
# O captcha do login (Turnstile) usa o MESMO widget do site.
captcha="${CAPTCHA_SECRET:-$(ler_env "$ENV_APP" TURNSTILE_SECRET_KEY)}"
[ -n "$captcha" ] || { echo "Erro: TURNSTILE_SECRET_KEY não encontrado em $ENV_APP."; exit 1; }

b64url() { openssl enc -base64 -A | tr '+/' '-_' | tr -d '='; }
hex() { openssl rand -hex "$1"; }
jwt_secret="$(hex 32)"
jwt() { # papel
  local agora exp cab corpo assinatura
  agora="$(date +%s)"; exp=$((agora + 5 * 365 * 24 * 3600))
  cab="$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | b64url)"
  corpo="$(printf '{"role":"%s","iss":"supabase","iat":%s,"exp":%s}' "$1" "$agora" "$exp" | b64url)"
  assinatura="$(printf '%s' "$cab.$corpo" | openssl dgst -binary -sha256 -hmac "$jwt_secret" | b64url)"
  printf '%s.%s.%s' "$cab" "$corpo" "$assinatura"
}

mkdir -p "$(dirname "$ENV_SB")"
tmp="$(mktemp "${ENV_SB}.XXXXXX")"
{
  echo "# Supabase da VPS (D-094). Gerado em $(date -u +%Y-%m-%dT%H:%M:%SZ). NÃO compartilhe este arquivo."
  echo "SITE_URL=$site"
  echo "SUPABASE_PUBLIC_URL=$publico"
  echo "SUPABASE_DADOS=${SUPABASE_DADOS:-/var/lib/bancas-supabase}"
  echo "JWT_EXPIRY=300"
  echo "POSTGRES_PASSWORD=$(hex 24)"
  echo "JWT_SECRET=$jwt_secret"
  echo "ANON_KEY=$(jwt anon)"
  echo "SERVICE_ROLE_KEY=$(jwt service_role)"
  echo "SECRET_KEY_BASE=$(hex 48)"
  echo "REALTIME_DB_ENC_KEY=$(hex 8)"
  echo "DASHBOARD_USERNAME=admin"
  echo "DASHBOARD_PASSWORD=$(hex 24)"
  echo "S3_PROTOCOL_ACCESS_KEY_ID=$(hex 16)"
  echo "S3_PROTOCOL_ACCESS_KEY_SECRET=$(hex 32)"
  echo "CAPTCHA_SECRET=$captcha"
} > "$tmp"
chmod 600 "$tmp"
mv "$tmp" "$ENV_SB"
echo "• Chaves novas geradas em $ENV_SB (permissão 600). Endereço público da API: $publico"
