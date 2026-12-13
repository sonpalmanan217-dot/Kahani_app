#!/usr/bin/env bash
# Runs the schema + RLS tests on a throwaway local Postgres (no Docker).
#   brew install postgresql@16
#   backend/supabase/tests/run_sql_tests.sh
# Steps: fresh cluster -> Supabase stubs -> v3 schema + v3 data -> v4 schema (twice:
# re-runnable) -> seed (twice) -> tests/*.sql. The cluster is deleted afterwards.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SUPA="$(dirname "$HERE")"
export LC_ALL=C LANG=C
export PATH="/opt/homebrew/opt/postgresql@16/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v initdb >/dev/null || { echo "initdb not found: brew install postgresql@16" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/kahani-pg.XXXXXX")"
SOCK="$(mktemp -d /tmp/kpg.XXXXXX)"   # unix socket paths must be short
PORT="${PGTEST_PORT:-$((54000 + RANDOM % 1000))}"
cleanup() {
  pg_ctl -D "$TMP/data" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$TMP" "$SOCK"
}
trap cleanup EXIT

initdb -D "$TMP/data" -U postgres --auth=trust -E UTF8 --locale=C >/dev/null
pg_ctl -D "$TMP/data" -o "-p $PORT -k $SOCK -c listen_addresses=''" -l "$TMP/pg.log" -w start >/dev/null || { cat "$TMP/pg.log" >&2; exit 1; }
export PGHOST="$SOCK" PGPORT="$PORT" PGUSER=postgres
createdb kahani_test
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d kahani_test)

run() { echo "== $(basename "$1")"; PGOPTIONS="-c client_min_messages=warning" "${PSQL[@]}" -f "$1" >/dev/null; }

run "$HERE/stubs/supabase_stub.sql"
run "$HERE/fixtures/schema_v3.sql"
run "$HERE/fixtures/v3_data.sql"
run "$SUPA/schema.sql"
run "$SUPA/schema.sql"          # must be re-runnable
run "$SUPA/seed.sql"
run "$SUPA/seed.sql"            # must be re-runnable
run "$HERE/helpers.sql"

fail=0
for f in "$HERE"/[0-9]*.sql; do
  echo "== $(basename "$f")"
  if out="$("${PSQL[@]}" -f "$f" 2>&1)"; then
    n=$(grep -c "ok - " <<<"$out" || true)
    echo "   $n checks passed"
  else
    fail=1
    grep -E "ok - |FAIL|ERROR" <<<"$out" | tail -5
  fi
done

# Fresh project path: stubs -> v4 schema -> seed, nothing else.
echo "== fresh install (no v3)"
createdb kahani_fresh
FRESH=(psql -X -q -v ON_ERROR_STOP=1 -d kahani_fresh)
for f in "$HERE/stubs/supabase_stub.sql" "$SUPA/schema.sql" "$SUPA/seed.sql"; do
  PGOPTIONS="-c client_min_messages=warning" "${FRESH[@]}" -f "$f" >/dev/null
done
counts="$("${FRESH[@]}" -tA -c "select (select count(*) from genres)||'/'||(select count(*) from series)||'/'||(select count(*) from episodes)||'/'||(select count(*) from shorts)")"
if [ "$counts" = "9/10/48/9" ]; then echo "   fresh install ok ($counts)"; else echo "   fresh install wrong counts: $counts"; fail=1; fi

if [ "$fail" -ne 0 ]; then echo "SQL TESTS FAILED"; exit 1; fi
echo "ALL SQL TESTS PASSED"
