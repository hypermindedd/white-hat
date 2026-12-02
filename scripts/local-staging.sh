#!/usr/bin/env bash
set -euo pipefail
umask 077
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo"

: "${WH_LOCAL_PG_BIN:?Set WH_LOCAL_PG_BIN to the PostgreSQL 16+ server bin directory}"
: "${WH_LOCAL_KEYCLOAK_HOME:?Set WH_LOCAL_KEYCLOAK_HOME to an extracted Keycloak distribution}"
pg_bin=$(cd -- "$WH_LOCAL_PG_BIN" && pwd)
keycloak_home=$(cd -- "$WH_LOCAL_KEYCLOAK_HOME" && pwd)
state=${WH_LOCAL_STATE:-"$repo/build/local-staging"}
mkdir -p -- "$state"
state=$(cd -- "$state" && pwd)
[[ -O "$state" && ! -L "$state/credentials.env" ]] || { echo 'Use a private state directory you own.' >&2; exit 2; }
chmod 700 "$state"
mkdir -p "$state/logs"

web_origin=https://127.0.0.1:29443
idp_origin=https://127.0.0.1:28443
issuer="$idp_origin/realms/whitehat-local"
api_origin=http://127.0.0.1:28081
pg_port=25432
if "$pg_bin/pg_ctl" -D "$state/postgres" status >/dev/null 2>&1; then
  echo 'The local PostgreSQL cluster is already running.' >&2
  exit 2
fi

runtime="$repo/build/self-hosted"
if [[ ! -x "$runtime/api/bin/api" ]]; then
  bash deploy/self-hosted/build.sh
fi
api="$runtime/api/bin/api"

if [[ ! -s "$state/credentials.env" ]]; then
  for name in PGPASSWORD WH_MIGRATION_PASSWORD WH_DATABASE_PASSWORD WH_SESSION_PASSWORD WH_KEYCLOAK_PASSWORD WH_LOCAL_OWNER_PASSWORD WH_LOCAL_SUPPORT_PASSWORD WH_LOCAL_ADMIN_PASSWORD; do
    printf '%s=%s\n' "$name" "$(openssl rand -hex 24)"
  done > "$state/credentials.env.pending"
  printf 'WH_WEB_SESSION_KEYS=%s\n' "$(openssl rand -base64 32)" >> "$state/credentials.env.pending"
  mv "$state/credentials.env.pending" "$state/credentials.env"
fi
# shellcheck disable=SC1091
source "$state/credentials.env"

if [[ ! -s "$state/truststore.p12" ]]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -keyout "$state/ca.key" -out "$state/ca.crt" -subj '/CN=White Hat local CA' > "$state/logs/tls.log" 2>&1
  openssl req -new -newkey rsa:2048 -nodes -keyout "$state/server.key" -out "$state/server.csr" -subj '/CN=localhost' >> "$state/logs/tls.log" 2>&1
  printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n' > "$state/tls.ext"
  openssl x509 -req -in "$state/server.csr" -CA "$state/ca.crt" -CAkey "$state/ca.key" -CAcreateserial -days 365 -extfile "$state/tls.ext" -out "$state/server.crt" >> "$state/logs/tls.log" 2>&1
  keytool -importcert -noprompt -alias wh-local -file "$state/ca.crt" -keystore "$state/truststore.p12" -storepass changeit >> "$state/logs/tls.log" 2>&1
fi

api_pid= idp_pid= web_pid= postgres_started=
cleanup() {
  local pid
  for pid in "$web_pid" "$api_pid" "$idp_pid"; do
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
  done
  for pid in "$web_pid" "$api_pid" "$idp_pid"; do
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null || true; fi
  done
  if [[ -n "$postgres_started" ]]; then "$pg_bin/pg_ctl" -D "$state/postgres" -m fast -w stop >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ ! -s "$state/postgres/PG_VERSION" ]]; then
  printf '%s\n' "$PGPASSWORD" > "$state/postgres.pw"
  "$pg_bin/initdb" -D "$state/postgres" -U postgres -A scram-sha-256 --pwfile="$state/postgres.pw" --encoding=UTF8 --no-locale > "$state/logs/initdb.log" 2>&1
  rm -f -- "$state/postgres.pw"
fi
"$pg_bin/pg_ctl" -D "$state/postgres" -l "$state/logs/postgres.log" -o "-h 127.0.0.1 -p $pg_port -c unix_socket_directories=" -w start >/dev/null
postgres_started=1

base_env=("PATH=$PATH" "HOME=$HOME" "JAVA_HOME=${JAVA_HOME:-}" "LANG=${LANG:-C}")
env -i "${base_env[@]}" PGHOST=127.0.0.1 PGPORT="$pg_port" PGDATABASE=postgres PGUSER=postgres PGPASSWORD="$PGPASSWORD" \
  WH_MIGRATION_PASSWORD="$WH_MIGRATION_PASSWORD" WH_DATABASE_PASSWORD="$WH_DATABASE_PASSWORD" \
  WH_SESSION_PASSWORD="$WH_SESSION_PASSWORD" WH_KEYCLOAK_PASSWORD="$WH_KEYCLOAK_PASSWORD" \
  "$runtime/bin/node" "$runtime/web/bootstrap-db.mjs"

if [[ ! -x "$state/keycloak/bin/kc.sh" ]]; then
  keycloak_copy=$(mktemp -d "$state/keycloak-copy.XXXXXX")
  cp -R "$keycloak_home/." "$keycloak_copy/"
  mv "$keycloak_copy" "$state/keycloak"
fi
mkdir -p "$state/keycloak/data/import"
WH_LOCAL_WEB_ORIGIN="$web_origin" node --input-type=module - "$state/keycloak/data/import/whitehat-local-realm.json" <<'JS'
import {readFileSync, writeFileSync} from 'node:fs';

const realm = JSON.parse(readFileSync('deploy/self-hosted/local-realm-template.json', 'utf8'));
const origin = process.env.WH_LOCAL_WEB_ORIGIN;
realm.realm = 'whitehat-local';
realm.clients[0].redirectUris = [`${origin}/auth/callback`];
realm.clients[0].webOrigins = [origin];
const [owner, support] = realm.users;
owner.username = 'wh-local-owner';
owner.credentials[0].value = '${WH_LOCAL_OWNER_PASSWORD}';
support.username = 'wh-local-support';
support.credentials[0].value = '${WH_LOCAL_SUPPORT_PASSWORD}';
writeFileSync(process.argv[2], JSON.stringify(realm), {mode: 0o600});
JS

env -i "${base_env[@]}" KC_DB=postgres KC_DB_URL="jdbc:postgresql://127.0.0.1:$pg_port/whitehat_keycloak" KC_DB_USERNAME=wh_keycloak KC_DB_PASSWORD="$WH_KEYCLOAK_PASSWORD" \
  KC_BOOTSTRAP_ADMIN_USERNAME=wh-local-admin KC_BOOTSTRAP_ADMIN_PASSWORD="$WH_LOCAL_ADMIN_PASSWORD" \
  WH_LOCAL_OWNER_PASSWORD="$WH_LOCAL_OWNER_PASSWORD" WH_LOCAL_SUPPORT_PASSWORD="$WH_LOCAL_SUPPORT_PASSWORD" \
  "$state/keycloak/bin/kc.sh" start --import-realm --hostname="$idp_origin" --http-host=127.0.0.1 --http-enabled=false --cache=local \
  --https-port=28443 --https-certificate-file="$state/server.crt" --https-certificate-key-file="$state/server.key" > "$state/logs/keycloak.log" 2>&1 &
idp_pid=$!

await_ready() {
  local pid=$1 name=$2 url=$3 attempt
  for ((attempt=0; attempt<90; attempt++)); do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    if curl --fail --silent --max-time 2 --cacert "$state/ca.crt" "$url" >/dev/null; then return 0; fi
    sleep 1
  done
  printf '%s failed to become ready. See %s/logs/%s.log\n' "$name" "$state" "$name" >&2
  return 1
}
await_ready "$idp_pid" keycloak "$issuer/.well-known/openid-configuration"

env -i "${base_env[@]}" JAVA_TOOL_OPTIONS="-Djavax.net.ssl.trustStore=\"$state/truststore.p12\" -Djavax.net.ssl.trustStorePassword=changeit" \
  WH_HOST=127.0.0.1 WH_PORT=28081 WH_DATABASE_URL="jdbc:postgresql://127.0.0.1:$pg_port/whitehat_api" \
  WH_DATABASE_USER=wh_api WH_DATABASE_PASSWORD="$WH_DATABASE_PASSWORD" WH_AUTH_ISSUER="$issuer" \
  WH_AUTH_JWKS_URL="$issuer/protocol/openid-connect/certs" WH_AUTH_AUDIENCE=whitehat-api \
  "$api" > "$state/logs/api.log" 2>&1 &
api_pid=$!
await_ready "$api_pid" api "$api_origin/api/v1/ready"

env -i "${base_env[@]}" NODE_EXTRA_CA_CERTS="$state/ca.crt" WH_LOCAL_STATE="$state" WH_WEB_ORIGIN="$web_origin" \
  WH_API_BASE="$api_origin" WH_OIDC_ISSUER="$issuer" WH_OIDC_CLIENT_ID=whitehat-web WH_ACCOUNT_CONSOLE_URL="$issuer/account/" \
  WH_WEB_SESSION_DATABASE_URL="postgresql://wh_sessions:$WH_SESSION_PASSWORD@127.0.0.1:$pg_port/whitehat_sessions" \
  WH_WEB_SESSION_KEYS="$WH_WEB_SESSION_KEYS" "$runtime/bin/node" --input-type=module > "$state/logs/web.log" 2>&1 <<'JS' &
import https from 'node:https';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import {createBff} from './build/self-hosted/web/server.mjs';

const state = process.env.WH_LOCAL_STATE;
const {server: bff} = createBff();
const server = https.createServer({
  key: readFileSync(join(state, 'server.key')),
  cert: readFileSync(join(state, 'server.crt')),
}, bff.listeners('request')[0]);
server.listen(29443, '127.0.0.1');
JS
web_pid=$!
await_ready "$web_pid" web "$web_origin/health"
printf 'WHITEHAT_LOCAL_READY %s\nPrivate state: %s\n' "$web_origin" "$state"

while kill -0 "$api_pid" "$idp_pid" "$web_pid" 2>/dev/null; do sleep 2; done
echo 'A local staging process exited. Check the local logs.' >&2
exit 1
