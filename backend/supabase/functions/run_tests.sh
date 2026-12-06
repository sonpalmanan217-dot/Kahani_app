#!/usr/bin/env bash
# Type-checks every Edge Function and runs the unit tests (no network, no secrets).
#   brew install deno
#   backend/supabase/functions/run_tests.sh
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.deno/bin:$PATH"
command -v deno >/dev/null || { echo "deno not found: brew install deno" >&2; exit 2; }
echo "== deno check"
deno check */index.ts
echo "== deno fmt --check"
deno fmt --check
echo "== deno lint"
deno lint
echo "== deno test"
deno test --allow-read --allow-env=UPDATE_FIXTURES tests/
