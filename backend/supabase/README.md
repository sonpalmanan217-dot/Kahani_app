# Kahani backend: Supabase

| File | What |
|---|---|
| `schema.sql` | Database schema v4 (tables, row level security, RPCs). Paste into Supabase > SQL Editor > Run. Safe to re-run; upgrades v3 in place. |
| `seed.sql` | Demo content (same as the app's bundled demo) + the "make me admin" snippet at the bottom. Run after `schema.sql`. Regenerate with `python3 scripts/gen_seed.py`. |
| `config.toml` | Supabase CLI config (Edge Functions settings). |
| `functions/` | Edge Functions: `video-token`, `publish-catalog`, `r2-upload-url`, `revenuecat-webhook`, `admob-ssv`, `delete-account`, `merge-guest`, `track` (app analytics → daily counts), `hermes` (scoped AI agent API, JSON + MCP; see `backend/hermes/README.md`) (+ `_shared/`). Secrets: `functions/.env.example`. |
| `tests/` | SQL + RLS tests on a throwaway local Postgres. |

API details for the app, admin panel and Hermes: `docs/CONTENT_CONTRACT.md`.

## Deploy the functions

```sh
brew install supabase/tap/supabase
cd backend
supabase login
supabase link --project-ref <PROJECT_REF>
cp supabase/functions/.env.example supabase/functions/.env   # fill it in, never commit it
supabase secrets set --env-file supabase/functions/.env
supabase functions deploy
```

## Tests (no Docker, no network, no secrets)

```sh
brew install postgresql@16 deno
backend/supabase/run_all_tests.sh        # seed freshness + SQL/RLS tests + deno check/lint/test
```
