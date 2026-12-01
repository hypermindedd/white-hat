#!/usr/bin/env bash
set -euo pipefail
umask 077
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

: "${WH_LOCAL_PG_BIN:?Set WH_LOCAL_PG_BIN as for local-staging.sh}"
pg_bin=$WH_LOCAL_PG_BIN
client_bin=${WH_LOCAL_PG_CLIENT_BIN:-$pg_bin}
state=${WH_LOCAL_STATE:-"$PWD/build/local-staging"}
workspace=${1:?Pass the workspaceId from test-local-staging.mjs}
decision=${2:?Pass the decisionId from test-local-staging.mjs}
uuid='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
[[ $workspace =~ $uuid && $decision =~ $uuid ]] || { echo 'Expected two UUIDs.' >&2; exit 2; }
curl --silent --fail --cacert "$state/ca.crt" https://127.0.0.1:29443/health >/dev/null
# shellcheck disable=SC1091
source "$state/credentials.env"
source_password=$PGPASSWORD

mkdir -p "$state/backups"
receipt=$(mktemp -d "$state/backups/restore.XXXXXX")
target_password=$(openssl rand -hex 24)
printf '%s\n' "$target_password" > "$receipt/password"
target_port=$(node -e "const s=require('node:net').createServer();s.listen(0,'127.0.0.1',()=>{console.log(s.address().port);s.close();});")
target_started=
cleanup() {
  if [[ -n "$target_started" ]]; then "$pg_bin/pg_ctl" -D "$receipt/target" -m fast -w stop >/dev/null 2>&1 || true; fi
  rm -f -- "$receipt/password"
}
trap cleanup EXIT

pg_source() { PGPASSWORD="$source_password" PGHOST=127.0.0.1 PGPORT=25432 PGUSER=postgres PGDATABASE=whitehat_api "$@"; }
pg_target() { PGPASSWORD="$target_password" PGHOST=127.0.0.1 PGPORT="$target_port" PGUSER=postgres PGDATABASE=postgres "$@"; }

counts_sql="SELECT count(*) FROM decisions; SELECT max(version::int) FROM flyway_schema_history WHERE success;"
source_counts=$(pg_source "$client_bin/psql" -AXqt -v ON_ERROR_STOP=1 -c "$counts_sql")
pg_source "$client_bin/pg_dump" --format=custom --file="$receipt/whitehat-api.dump"
restore_started=$SECONDS
"$pg_bin/initdb" -D "$receipt/target" -U postgres -A scram-sha-256 --pwfile="$receipt/password" --encoding=UTF8 --no-locale > "$receipt/init.log" 2>&1
rm -f -- "$receipt/password"
"$pg_bin/pg_ctl" -D "$receipt/target" -l "$receipt/target.log" -o "-h 127.0.0.1 -p $target_port -c unix_socket_directories=" -w start >/dev/null
target_started=1
pg_target "$client_bin/pg_restore" --exit-on-error --single-transaction --no-owner --no-privileges --dbname=postgres "$receipt/whitehat-api.dump"
restore_seconds=$((SECONDS - restore_started))
target_counts=$(pg_target "$client_bin/psql" -AXqt -v ON_ERROR_STOP=1 -c "$counts_sql")
[[ $source_counts == "$target_counts" ]]

checks=$(pg_target "$client_bin/psql" -AXqt -v ON_ERROR_STOP=1 -v workspace="$workspace" -v decision="$decision" <<'SQL'
CREATE ROLE wh_restore_reader NOLOGIN NOSUPERUSER NOBYPASSRLS;
GRANT SELECT ON decisions TO wh_restore_reader;
BEGIN;
SET LOCAL ROLE wh_restore_reader;
SET LOCAL whitehat.workspace TO '00000000-0000-4000-8000-000000000000';
SELECT count(*) FROM decisions WHERE id = :'decision'::uuid;
SET LOCAL whitehat.workspace TO :'workspace';
SELECT count(*) FROM decisions WHERE id = :'decision'::uuid;
ROLLBACK;
SQL
)
[[ $checks == $'0\n1' ]]
node - "$target_counts" "$restore_seconds" <<'JS' | tee "$receipt/receipt.json"
const [count, migration] = process.argv[2].split('\n').map(Number);
console.log(JSON.stringify({check: 'local_backup_restored_on_independent_cluster', pass: true,
  database: 'whitehat_api', decisions: count, migration, seconds: Number(process.argv[3]), rls: true}));
JS
printf 'Private backup and receipt: %s\n' "$receipt"
