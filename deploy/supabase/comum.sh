# shellcheck shell=bash disable=SC2034
# Funções compartilhadas pelos scripts do Supabase na VPS (D-094).
# Não executar direto: os outros scripts fazem `source` deste arquivo.
# Nenhuma função aqui imprime segredo.

AQUI_SB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RAIZ="$(cd "$AQUI_SB/../.." && pwd)"
ENV_SB="${SUPABASE_ENV_FILE:-/etc/bancas/supabase.env}"
ENV_APP="${BANCAS_ENV_FILE:-/etc/bancas/bancas.env}"

# docker compose do Supabase. SUPABASE_COMPOSE_EXTRA permite um arquivo a mais (o CI publica portas locais).
sb() {
  # shellcheck disable=SC2086
  docker compose --env-file "$ENV_SB" -f "$AQUI_SB/docker-compose.yml" ${SUPABASE_COMPOSE_EXTRA:-} "$@"
}

# psql dentro do container do banco. pg = dono dos objetos do site; admin = superusuário (só manutenção).
psql_pg()    { sb exec -T db psql -h localhost -U postgres -d postgres -v ON_ERROR_STOP=1 -X -q "$@"; }
psql_admin() { sb exec -T db psql -h localhost -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -X -q "$@"; }

# Lê UMA variável de um arquivo .env sem executar o arquivo (valores podem ter JSON e aspas).
ler_env() {
  local arquivo="$1" nome="$2" linha
  [ -r "$arquivo" ] || return 0
  linha="$(grep -E "^${nome}=" "$arquivo" | tail -n 1 || true)"
  linha="${linha#*=}"
  linha="${linha%\"}"; linha="${linha#\"}"
  linha="${linha%\'}"; linha="${linha#\'}"
  printf '%s' "$linha"
}

# Troca (ou acrescenta) NOME=valor num arquivo .env, sem passar o valor pela linha de comando de outro programa.
gravar_env() {
  local arquivo="$1" nome="$2" valor="$3" tmp
  tmp="$(mktemp "${arquivo}.XXXXXX")"
  chmod 600 "$tmp"
  if [ -f "$arquivo" ]; then grep -vE "^${nome}=" "$arquivo" > "$tmp" || true; fi
  printf '%s=%s\n' "$nome" "$valor" >> "$tmp"
  mv "$tmp" "$arquivo"
}

saude() { # status de saúde de um serviço (healthy, starting, unhealthy ou vazio)
  local id
  id="$(sb ps -q "$1" 2>/dev/null | head -n 1)"
  [ -n "$id" ] || return 0
  docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null || true
}

esperar() { # esperar "descrição" segundos comando...
  local desc="$1" limite="$2" i=0
  shift 2
  printf '  aguardando %s' "$desc"
  until "$@" >/dev/null 2>&1; do
    i=$((i + 2))
    if [ "$i" -ge "$limite" ]; then printf ' FALHOU (%ss)\n' "$limite"; return 1; fi
    printf '.'
    sleep 2
  done
  printf ' ok\n'
}

esta_saudavel() { [ "$(saude "$1")" = "healthy" ]; }
consulta_verdadeira() { [ "$(psql_admin -tA -c "$1" 2>/dev/null | tr -d '[:space:]')" = "t" ]; }

# Chama a saúde do tenant do Realtime por dentro do container: é isso que faz o
# Realtime criar as tabelas dele (realtime.messages) na primeira vez.
cutucar_realtime() {
  sb exec -T realtime sh -c 'curl -sSf -o /dev/null -H "Authorization: Bearer $ANON_KEY_SAUDE" http://localhost:4000/api/tenants/realtime-dev/health' >/dev/null 2>&1 || true
}
realtime_pronto() {
  cutucar_realtime
  consulta_verdadeira "select to_regclass('realtime.messages') is not null and to_regprocedure('realtime.send(jsonb,text,text,boolean)') is not null"
}
