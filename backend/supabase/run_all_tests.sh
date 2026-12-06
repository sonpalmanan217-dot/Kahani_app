#!/usr/bin/env bash
# Everything for backend/supabase: seed freshness, SQL/RLS tests, Edge Function tests.
set -euo pipefail
cd "$(dirname "$0")"
python3 scripts/gen_seed.py --check
tests/run_sql_tests.sh
functions/run_tests.sh
