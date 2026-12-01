#!/usr/bin/env bash
set -euo pipefail
runtime="${1:?Provide the unpacked White Hat runtime}"
pg_bin="${WH_C2_SERVER_BIN:?Provide the PostgreSQL server bin directory}"
fixture="$(mktemp -d)"
launcher_pid=

cleanup() {
  if [[ -n "$launcher_pid" ]]; then
    kill -TERM "$launcher_pid" 2>/dev/null || true
    wait "$launcher_pid" 2>/dev/null || true
  fi
  "$pg_bin/pg_ctl" -D "$fixture/postgres" stop -m fast >/dev/null 2>&1 || true
  rm -rf -- "$fixture"
}
trap cleanup EXIT

export PGHOST=127.0.0.1 PGPORT=15436 PGUSER=postgres PGDATABASE=postgres
export WH_PORT=18081 WH_WEB_PORT=18080
export PGPASSWORD="$(openssl rand -hex 24)"
export WH_MIGRATION_PASSWORD="$(openssl rand -hex 24)"
export WH_DATABASE_PASSWORD="$(openssl rand -hex 24)"
export WH_SESSION_PASSWORD="$(openssl rand -hex 24)"
export WH_KEYCLOAK_PASSWORD="$(openssl rand -hex 24)"
umask 077
printf '%s\n' "$PGPASSWORD" > "$fixture/password"
"$pg_bin/initdb" -D "$fixture/postgres" -U "$PGUSER" \
  --auth-host=scram-sha-256 --auth-local=trust --no-locale -E UTF8 --pwfile="$fixture/password" >/dev/null
rm -- "$fixture/password"
"$pg_bin/pg_ctl" -D "$fixture/postgres" -o "-h $PGHOST -p $PGPORT -k $fixture" \
  -l "$fixture/postgres.log" -w start >/dev/null

"$runtime/bin/node" "$runtime/web/bootstrap-db.mjs"
"$runtime/bin/node" "$runtime/web/bootstrap-db.mjs"
schema_version="$("$pg_bin/psql" -XAtq -v ON_ERROR_STOP=1 -d whitehat_api \
  -c 'SELECT version FROM flyway_schema_history WHERE success ORDER BY installed_rank DESC LIMIT 1')"
[[ "$schema_version" == 12 ]]

export WH_DATABASE_USER=wh_api
export WH_DATABASE_URL="jdbc:postgresql://$PGHOST:$PGPORT/whitehat_api"
export WH_WEB_SESSION_DATABASE_URL="postgresql://wh_sessions:$WH_SESSION_PASSWORD@$PGHOST:$PGPORT/whitehat_sessions"
export WH_WEB_SESSION_KEYS="$(openssl rand -base64 32)"
export WH_WEB_ORIGIN=https://web.example.invalid
export WH_OIDC_ISSUER=https://idp.example.invalid/realms/whitehat
export WH_OIDC_CLIENT_ID=whitehat-web WH_AUTH_AUDIENCE=whitehat-api
export WH_VOICE_PILOT=0 WH_G001_PILOT=0
unset PGPASSWORD WH_MIGRATION_PASSWORD WH_SESSION_PASSWORD WH_KEYCLOAK_PASSWORD

bash "$runtime/start.sh" > "$fixture/runtime.log" 2>&1 &
launcher_pid=$!
origin="http://127.0.0.1:$WH_WEB_PORT"
for ((attempt=0; attempt<60; attempt++)); do
  if curl -fsS --max-time 1 "$origin/health" > "$fixture/health.json" 2>/dev/null; then break; fi
  if ! kill -0 "$launcher_pid" 2>/dev/null; then cat "$fixture/runtime.log"; exit 1; fi
  sleep 1
done
"$runtime/bin/node" -e 'const health=require(process.argv[1]); if (health.status!=="ok" || health.service!=="web-bff") process.exit(1)' "$fixture/health.json"
curl -fsS --max-time 5 "http://127.0.0.1:$WH_PORT/api/v1/ready" >/dev/null
curl -fsS --max-time 5 "$origin/style.css" > "$fixture/style.css"
cmp "$fixture/style.css" "$runtime/second-mind/public/style.css"
for endpoint in /bff/session /bff/api/v1/me; do
  [[ "$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "$origin$endpoint")" == 401 ]]
done
echo 'PASS: extracted runtime, repeatable database bootstrap, Flyway V12, readiness, shared CSS and anonymous access denial'
