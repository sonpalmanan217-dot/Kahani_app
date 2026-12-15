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

## Store-review settings (keep them)

- **`REVENUECAT_ALLOW_SANDBOX=true`, permanently** (already set on the live project). Apple
  reviews every release with a sandbox purchase; without it the reviewer pays and Exclusive
  series still say "Premium only". Only sandbox / TestFlight / licence-tester accounts can
  make sandbox purchases, and their Premium lapses within minutes to hours. The RevenueCat
  webhook must send "Production and Sandbox". The functions treat a missing value as true.
- **`REVENUECAT_SECRET_API_KEY`** (optional, recommended for iPhone): a RevenueCat v1 secret
  key (`sk_...`). video-token then confirms a purchase with RevenueCat itself when the webhook
  is late (no "locked" right after paying), and delete-account deletes the RevenueCat customer
  of users with no running store subscription. `supabase secrets set REVENUECAT_SECRET_API_KEY=sk_...`
- **Store subscriptions are never cancelled by delete-account** (only the store can do that).
  Its answer says `subscription: "active"` with the store's subscription page when one is
  still running, so the app can tell the viewer to cancel there. Guests (anonymous sessions)
  can delete their data the same way.
- **Premium-only parts live only in Exclusive series** (Android v1 has no Premium). The
  database refuses `access = 'premium'` on a part of a normal series (trigger
  `episodes_premium_placement`; demo rows exempt), the admin panel says why.
  Switch: `alter database postgres set kahani.premium_parts_allowed = 'on';`, only once every
  platform sells Premium.
- **Free launch: only free episodes of non-exclusive series go live.** `admin_review` refuses
  to publish anything else (and Shorts of an exclusive series or linked to such an episode),
  Hermes accepts only `access: "free"` and never `exclusive: true`, and publish-catalog lists
  only free parts of non-exclusive series (plus Shorts that link none or a listed one).

## Plan and uptime (Free plan risk)

Use the **Pro plan** for the live project before builds go to review. The Free plan pauses a
project after about a week of low activity and caps Edge Function calls (video-token, track
and admob-ssv all count): App Review, resubmissions and Play's 14-day closed test can sit idle
that long, and a paused project means no catalog refresh and no video tokens for reviewers.
While builds are in review, also run an uptime check every 5 minutes on
`https://kahani-media.tracksync.tech/catalog/v1.json` and on
`https://<PROJECT_REF>.supabase.co/functions/v1/video-token` (expects 401 without a token)
and alert the owner.

## Data retention (cron `kahani-retention-cleanup`, daily)

`retention_cleanup()` prunes: rewarded-ad log after 30 days, rate-limit rows (including
per-user view counters) after 2 days, analytics totals (per-part 120 days, the rest 400),
Supabase Auth's sign-in audit log (IP addresses) after 90 days (skipped if the database role
may not touch `auth`; then turn off "audit logs in the database" under Authentication
settings), and guest accounts unused for 12 months. The app's "Share usage data" switch can
call `rpc/analytics_forget` to delete the viewer's own analytics record at once.

## Content safeguards (owner policy)

- The `news` genre is labelled "Explained" / "जानिए": explainers only, no current affairs or
  breaking news (Play's News policy; India's IT Rules news-publisher duties).
- Give Hermes agent keys `review.write` only when a person supervises them: a human should
  approve Mythology and Devotional episodes before they go live.

