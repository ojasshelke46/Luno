#!/usr/bin/env bash
# Applies every Supabase migration to a throwaway local Postgres and runs the
# row-level-security tests in supabase/tests/rls-test.sql. Nothing touches the
# real Supabase project. Needs Postgres client/server binaries on PATH
# (initdb, pg_ctl, psql).
#
# Usage: scripts/test-supabase-schema.sh

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d)"
port="${LUNO_TEST_PG_PORT:-55432}"

cleanup() {
  pg_ctl -D "$work_dir/data" stop >/dev/null 2>&1 || true
  rm -rf "$work_dir"
}
trap cleanup EXIT

run_psql() {
  psql -h 127.0.0.1 -p "$port" -U postgres -v ON_ERROR_STOP=1 -q "$@"
}

initdb -D "$work_dir/data" -U postgres --auth=trust >/dev/null
pg_ctl -D "$work_dir/data" -o "-c listen_addresses=127.0.0.1 -p $port -c unix_socket_directories=''" -l "$work_dir/pg.log" start >/dev/null
sleep 1

run_psql -c "create database luno"
run_psql -d luno -f "$repo_root/supabase/tests/supabase-auth-stub.sql"
for migration in "$repo_root"/supabase/migrations/*.sql; do
  run_psql -d luno -f "$migration"
done

results="$(run_psql -d luno -f "$repo_root/supabase/tests/rls-test.sql" 2>&1 | sed -E 's/^psql:[^ ]+ NOTICE: +//' | grep -E 'PASS|FAIL|ERROR' || true)"
echo "$results"

if echo "$results" | grep -qE 'FAIL|ERROR'; then
  echo "Schema test FAILED."
  exit 1
fi
echo "All schema/RLS checks passed."
