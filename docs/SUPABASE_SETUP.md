# Supabase Cloud setup for Kahani (detailed)

> **Free launch update, 15 December 2026.** The advertising, subscriptions, paid content and related store steps below describe the previous plan. Do not configure them for this version. The linked checklist supersedes conflicting setup and submission advice. See the [current release checklist](store/independent-audit/owner-checklist.md) and follow it for this release.

Three parts, in this order:
- **Part A (now, ~25 min):** project, extensions, database, sign-in settings, keys.
- **Part B (after Cloudflare R2 + media Worker exist, ~15 min):** server functions + secrets, catalog timer, daily cleanup. Claude runs the commands; you only paste secrets into one file.
- **Part C (after the app exists in Play Console, ~30 min):** Google + Apple sign-in.

Never paste into chat: the database password, the **secret** key (`sb_secret_…`), R2 secret keys, the Apple `.p8` key. Everything else in this guide is safe to share with Claude.

---

## Part A — project and database

### A1. Account and organization (3 min)
1. Open **https://supabase.com** → **Start your project** / **Sign in**.
2. Choose **Continue with GitHub** (account `sonpalmanan217-dot`) — easiest, since the code lives there. (Google login also fine.)
3. It asks to create an **organization**:
   - Name: `Kahani`
   - Type: **Personal**
   - Plan: **Pro – $25/month**. If you start on Free to try things out, upgrade to Pro **before the first store upload** (see "Why Pro before the stores" at the end).
   - **Create organization**.

### A2. Create the project (5 min)
1. **New project** (or it opens automatically).
2. Fill in:
   - **Organization:** Kahani
   - **Project name:** `kahani`
   - **Database password:** click **Generate a password** → **Copy** → save it in your password manager / Notes. (Needed only for direct database access; you won't type it daily.)
   - **Region:** **South Asia (Mumbai)** — closest to your viewers; it can't be changed later.
   - Leave "Enable Data API" ON and "Enable automatic RLS" as default.
3. **Create new project** → wait ~2 minutes until the dashboard says the project is healthy (green).
4. Note the **project ref**: the random id in the browser URL, e.g. `https://supabase.com/dashboard/project/abcdwxyz…` → `abcdwxyz…`. Your API URL is `https://<ref>.supabase.co`.

### A3. Turn on the two extensions (1 min)
1. Left sidebar → **Database** → **Extensions**.
2. Search **pg_cron** → toggle **ON** → keep the default schema → **Enable extension**.
3. Search **pg_net** → toggle **ON** → **Enable extension**.

### A4. Create the database (3 min)
1. Tell Claude **"copy schema"** → the full `backend/supabase/schema.sql` is put on your clipboard.
2. Left sidebar → **SQL Editor** → **+ New query** (or "New SQL snippet").
3. Click in the editor → **Cmd+V** → **Run** (bottom right, or Cmd+Enter).
4. Expected: "Success. No rows returned" (it takes 5–20 seconds). If a red error appears, screenshot it to Claude.
   - If it warns "This query has destructive operations" → that's the re-runnable `drop ... if exists` lines → **Run this query**.
5. Do **not** run `seed.sql` (demo stories).
6. Check: left sidebar → **Table Editor** shows tables like `genres`, `series`, `episodes`, `shorts`, `profiles`, `entitlements`, `analytics_daily`, `hermes_agents`. `genres` already has 9 rows.

### A5. Sign-in providers (4 min)
Left sidebar → **Authentication** → **Sign In / Providers** (in some versions: Authentication → Providers, plus a "Sign In" settings tab).
1. Under **User Signups / Settings**:
   - **Allow new users to sign up:** ON
   - **Allow manual linking:** **ON** (lets a guest upgrade to Google/Apple and keep their list, unlocks and Premium)
   - **Allow anonymous sign-ins:** **ON** (every phone gets a user id)
   - **Confirm email:** ON (only the admin panel uses e-mail)
   - **Save**.
2. Providers list:
   - **Email:** enabled (default). Used only by the admin panel login.
   - **Phone:** leave **disabled**.
   - **Google** and **Apple:** leave for **Part C**.

### A6. Rate limits (2 min)
**Authentication** → **Rate Limits**:
- **Rate limit for anonymous users** (sign-ins per hour per IP): set **500** (many Jio/Airtel users share one IP, but each new guest is a billed MAU and a fresh per-user rate-limit budget; 2000/h lets one IP create ~48,000 accounts a day). Watch **Authentication › Users** growth after launch; raise it only if real users report "can't start", lower it if guests spike.
- **Rate limit for token refreshes:** raise to **2000** if it's lower.
- **Rate limit for sign-ups and sign-ins:** raise to **300–500**.
- **Save changes.**

### A7. URL settings (1 min, finish later)
**Authentication** → **URL Configuration**:
- **Site URL:** leave as is for now. After the admin panel is deployed on Cloudflare Pages (e.g. `https://kahani-admin.pages.dev`), put that address here and under **Redirect URLs**.

### A8. Copy the keys (2 min)
Left sidebar → **Project Settings** (gear) → **API Keys**. Kahani uses the **new** keys only.
Ignore the **Legacy API keys** tab (`anon` / `service_role`, starting `eyJ…`): Supabase retires them in early 2027 and nothing in Kahani needs them.
- **Publishable key** (starts `sb_publishable_…`) → **send to Claude**. It is public: it goes into the app (`SUPABASE_PUBLISHABLE_KEY`) and the admin panel (`VITE_SUPABASE_PUBLISHABLE_KEY`).
- **Secret keys** → the **default** key (starts `sb_secret_…`; click the eye to reveal, then copy) → **save in your password manager. Never send it.** You paste it yourself in two places only: one SQL command (B3) and, later, the packaging server's `.env` (`SUPABASE_SECRET_KEY`). The Edge Functions get it automatically; do **not** put it in `backend/supabase/functions/.env`.
- **Project URL:** Project Settings → **Data API** (or API) → `https://<ref>.supabase.co` → **send to Claude**.
- **JWT Keys** tab: nothing to change. If it shows ECC/RSA "JWT signing keys", that's fine: the functions check viewers through Supabase Auth, not a shared JWT secret.

### A9. Supabase CLI on this Mac (3 min)
In Terminal:
```sh
brew install supabase/tap/supabase
supabase login
```
A browser tab opens → **Authorize**. Tell Claude **"logged in"**. Claude links the project and deploys from here.

**Part A done →** send Claude: project URL, publishable key (`sb_publishable_…`), "logged in". Then Cloudflare (R2 + media Worker).

---

## Part B — server functions, catalog timer, cleanup (after Cloudflare)

Needs from Cloudflare: the media Worker address, the R2 account id + an R2 API token (access key id + secret), and the shared `MEDIA_TOKEN_SECRET` (Claude generates it and sets it in both places).

### B1. Secrets file (5 min, you + Claude)
1. Claude creates `backend/supabase/functions/.env` (git-ignored) with everything it can fill: `MEDIA_TOKEN_SECRET` (random), `MEDIA_BASE_URL`, `R2_ACCOUNT_ID`, `R2_BUCKET`, `ALLOWED_ORIGINS`, `REVENUECAT_WEBHOOK_AUTH` (random), `ADMOB_SSV_REQUIRED=true`, `AD_CLAIM_MIN_ACCOUNT_AGE_SEC=0`, `AD_UNLOCK_EPISODES=3`, `REVENUECAT_ALLOW_SANDBOX=true`.
   `REVENUECAT_ALLOW_SANDBOX=true` stays on **permanently** (it is already set on the live project). Apple's reviewers buy Premium with sandbox accounts for the first release and for every update, and the server must count those purchases. Only TestFlight and sandbox Apple IDs can make sandbox purchases, and they expire within hours, so real users can't use it to get free Premium. Set the RevenueCat webhook to **Production and Sandbox** to match.
2. You open it (`open -e backend/supabase/functions/.env`) and paste only the secrets: `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, and later `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID`, `APPLE_PRIVATE_KEY` (Part C), `ADMOB_AD_UNIT_IDS` (AdMob step). Save.

### B2. Deploy (Claude, 5 min)
Claude runs from `backend/`: `supabase link --project-ref <ref>`, `supabase secrets set --env-file supabase/functions/.env`, `supabase functions deploy`.
Check: **Edge Functions** page lists `video-token`, `publish-catalog`, `r2-upload-url`, `revenuecat-webhook`, `admob-ssv`, `delete-account`, `merge-guest`, `track`, `hermes`.

### B3. Catalog timer + daily cleanup (you, 3 min)
1. **SQL Editor → New query**, paste, put your **secret key** (`sb_secret_…`) between the quotes, **Run**:
   ```sql
   select vault.create_secret('<sb_secret_...>', 'kahani_secret_key');
   ```
   The timer sends it to `publish-catalog` in the `apikey` header (never as a Bearer token).
2. Claude gives you the final `cron.schedule(...)` commands (catalog timer + daily cleanup) with your project ref filled in → paste → **Run**.
3. After 2 minutes Claude checks the job runs and the catalog opens on the media Worker.

### B4. First admin (2 min, after the admin panel is deployed)
1. Open the admin panel → sign up / sign in with your e-mail (confirm the e-mail).
2. Supabase → **Authentication → Users** → copy your user's **UID**.
3. SQL Editor: `insert into public.admins (user_id, role) values ('<UID>', 'owner');` → Run. Reload the admin panel.

---

## Part C — Google and Apple sign-in (after the app exists in Play Console)
Follow `docs/LAUNCH_CHECKLIST.md` steps **1b** (Google Cloud: Web + Android + iOS OAuth clients; Android needs the **Play App Signing SHA-1** from Play Console → App integrity) and **1c** (Apple: enable Sign in with Apple on the App ID, create the `.p8` key). Then Supabase → Authentication → Providers → **Google** (Client IDs: `<web>,<ios>`, secret = web client secret) and **Apple** (Client ID `tech.tracksync.kahani`) → Save.

Sign-in is optional in Kahani, so the app works for reviewers even before Part C; but finish it before submitting so "Continue with Google/Apple" works.

---

## Why Pro before the stores
- The **Free** plan **pauses** a project after about a week with little traffic. App Review and the 14-day Play closed test can be quiet for days. A paused backend shows reviewers an empty app, which is a rejection (Apple Guideline 2.1).
- Free also caps **Edge Function calls at 500,000 a month** (about 1,000–1,500 daily users), and `video-token`, `track` and `admob-ssv` all count. One popular reel can use that up, and then nobody can play a story.
- So: be on **Pro ($25/month)** before the first upload. `docs/LAUNCH_CHECKLIST.md` step 1.2 and `docs/SCALING.md` say the same.
- If you must stay on Free for a short time: add a free uptime monitor (for example UptimeRobot) that opens `https://kahani-media.tracksync.tech/catalog/v1.json` and the `video-token` function every 5 minutes and e-mails you on failure, and check Project Settings → Usage daily. Upgrade the moment any limit passes about 70%.
