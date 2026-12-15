# Kahani launch checklist (owner steps)

> **Free launch update, 15 December 2026.** This version is free: no ads, no subscriptions, no in-app purchases and no paid parts. Steps 6 and 7 (AdMob, RevenueCat) and every step marked **Later update (not this release)** belong to a separate monetized update. Do not configure them for this version. The linked checklist supersedes conflicting setup and submission advice. See the [current release checklist](store/independent-audit/owner-checklist.md) and follow it for this release.

Everything that only **you** can do, in the order to do it. Each step says where to click
and what to paste. Tick the boxes as you go. Plan **one to two days** for steps 1–9 and
**one to three weeks** for the store reviews (steps 10–11).

You will collect a few secret values on the way. Keep them in a password manager
(1Password, Bitwarden, Google Password Manager). **Never** paste a secret into the app,
the admin panel's `.env`, a chat or a Git commit. The project's `.gitignore` already
keeps `.env` files out of Git; do not remove it.

| Secret | Where it comes from | Where it goes |
|---|---|---|
| Supabase **secret key** (`sb_secret_…`, the "default" one) | Supabase › Project Settings › API Keys › Secret keys | the cron (Vault, step 4) and the packaging server `.env` as `SUPABASE_SECRET_KEY` (step 8). The Edge Functions get it automatically (`SUPABASE_SECRET_KEYS`): never set it as a function secret. Kahani does not use the legacy `service_role` key. |
| `MEDIA_TOKEN_SECRET` | you generate it (step 3.3) | Cloudflare Worker secret **and** Supabase function secret (same value) |
| R2 access key id + secret | Cloudflare › R2 › Manage API tokens | Supabase function secrets, packaging server `.env` |
| `REVENUECAT_WEBHOOK_AUTH` (later update only, not this release) | you generate it (step 7.4) | Supabase function secret **and** RevenueCat webhook settings |
| Android upload keystore + passwords | you generate it (step 10.3) | your computer only (`app/android/key.properties`) |
| Google **Web** client **secret** | Google Cloud › Credentials (step 1b.4) | Supabase › Auth › Providers › Google only |
| Apple Sign in **key** (`.p8`) | Apple Developer › Keys (step 1c.4) | Supabase function secret `APPLE_PRIVATE_KEY` (account deletion revokes Apple sign-in) and your password manager |

Public values (fine to put in the app and admin panel): Supabase URL, Supabase **publishable**
key (`sb_publishable_…`; never the legacy `anon` key), media domain, Google OAuth **client ids**
(Web, Android, iOS — ids, not secrets).

To generate a long random secret on a Mac: open Terminal and run `openssl rand -base64 48`.

---

## 0. Tools on your computer (once, 15 minutes)

```sh
# Mac with Homebrew (https://brew.sh)
brew install node supabase/tap/supabase python@3.12 ffmpeg
# Flutter: https://docs.flutter.dev/get-started/install (stable channel)
```

- [ ] `node -v` shows 20 or newer, `supabase --version` and `flutter --version` work.
- [ ] Download the project folder (or `git clone` your repository) and open Terminal in it.

---

## 1. Supabase project (database, sign-in, functions)

1. [ ] https://supabase.com › **New project**. Region: **Mumbai (ap-south-1)**. Save the database password.
2. [ ] **Billing › upgrade to Pro** ($25/month). The free plan pauses idle projects and its quotas are far too small for 10k users.
3. [ ] **SQL Editor › New query** › paste the whole of `backend/supabase/schema.sql` › **Run**. It is safe to run again later (it upgrades in place). On an existing project, run it again **before** deploying updated Edge Functions (e.g. `video-token` reads the new `series.exclusive` column).
4. [ ] Optional, for testing only: paste `backend/supabase/seed.sql` › **Run** (demo stories). Delete demo rows before launch (the commands are at the top of `seed.sql`).
5. [ ] **Authentication › Sign In / Providers**:
   - [ ] **Allow anonymous sign-ins: ON** (every phone gets a user id for tokens and limits).
   - [ ] **Allow manual linking: ON** (Google/Apple sign-in upgrades the anonymous user in place, so viewers keep their list, unlocks and Premium). If that Google/Apple account already has a Kahani user, the app signs in to that one instead: My List, likes and progress from this phone are merged into it by the app, ad unlocks and Premium of the guest are moved by the `merge-guest` function (step 3), and store purchases follow through RevenueCat (the app syncs them; **Restore purchases** in Premium also works).
   - [ ] **Google: ON** and **Apple: ON** — the values come from steps 1b and 1c below.
   - [ ] **Phone: leave OFF for launch.** Sign-in is Google (Android + iPhone) and Apple (iPhone). Phone OTP needs Indian DLT registration (slow); the code is kept in the app and switched off. Later: turn Phone ON with an SMS provider (MSG91, Twilio, Vonage…) after DLT approval, add `"PHONE_LOGIN": "true"` to `config/prod.json` and release an update.
   - [ ] **Email: ON** (only the admin panel uses e-mail sign-in).
6. [ ] **Authentication › Rate Limits**: raise **anonymous sign-ins per hour per IP** to about **2,000** (many Indian mobile users share one IP through Jio/Airtel). Raise **token refreshes / sign-ins** (the "Token refreshes" and "Sign-ups and sign-ins" limits) the same way.
7. [ ] **Authentication › URL Configuration**: Site URL = your admin panel address (step 5), e.g. `https://admin.yourdomain.com`.
8. [ ] **Project Settings › API Keys**: copy the **Project URL**, the **Publishable key** (`sb_publishable_…`, public: app + admin panel) and the **default Secret key** (`sb_secret_…`, secret!: password manager, then the cron in step 4 and the packaging server in step 8). Kahani uses only these new keys, never the **Legacy API keys** tab (`anon` / `service_role`, retired by Supabase in early 2027). The **JWT Keys** tab needs nothing: new asymmetric signing keys are fine, the functions check viewers through Supabase Auth.
   After the launch checks pass (step 9.2), you may click **Disable legacy API keys** (Legacy tab; reversible) to prove nothing depends on them.

---

## 1b. Google sign-in (Google Cloud, 30 minutes)

The app uses Google's native account sheet and sends the ID token to Supabase. You
create **three OAuth clients** in one Google Cloud project. Have your final app ids ready
(Android `applicationId` and iOS bundle id, steps 10.2 and 11.2 — today both are
`tech.tracksync.kahani`); if you change them later, update the Android and iOS clients.

1. [ ] https://console.cloud.google.com › create (or pick) a project, e.g. **Kahani**.
2. [ ] **APIs & Services › OAuth consent screen** (Google Auth Platform › Branding):
   - User type **External**; app name **Kahani**, support e-mail, logo (optional), **App domain**: home page, privacy policy and terms URLs (the same as `PRIVACY_URL` / `TERMS_URL`), developer contact e-mail.
   - **Authorized domains**: your website domain **and** `<PROJECT_REF>.supabase.co`.
   - **Data access / Scopes**: only `openid`, `.../auth/userinfo.email`, `.../auth/userinfo.profile` (no sensitive scopes, so no Google verification review).
   - **Audience › Publish app** (move from "Testing" to "In production"), otherwise only listed test users can sign in.
3. [ ] **Credentials › Create credentials › OAuth client ID › Web application**, name `Kahani Supabase`:
   - Authorized redirect URI: `https://<PROJECT_REF>.supabase.co/auth/v1/callback`.
   - Copy the **Client ID** (`…apps.googleusercontent.com`) → this is `GOOGLE_WEB_CLIENT_ID`. Copy the **Client secret** (secret!).
4. [ ] **Create credentials › OAuth client ID › Android**, name `Kahani Android`, package name `tech.tracksync.kahani`, **SHA-1** fingerprint. Create **one Android client per signing key** (same package name, different SHA-1):
   - **Debug key** (for `flutter run` on your phone): `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android` → copy the `SHA1:` line.
   - **Upload key** (step 10.3): `keytool -list -v -keystore ~/kahani-upload.jks -alias upload` → `SHA1:`.
   - **Play App Signing key** (what users' phones actually run): Play Console › your app › **Test and release › App integrity › App signing** › "App signing key certificate" › **SHA-1**. Without this one, Google sign-in works in your tests but fails for every Play Store user (error `DEVELOPER_ERROR` / "clientConfigurationError").
   - Nothing from the Android clients goes into the app; Google matches the app by package name + SHA-1.
5. [ ] **Create credentials › OAuth client ID › iOS**, name `Kahani iOS`, bundle id `tech.tracksync.kahani` (your final one), App Store ID / Team ID optional. Copy:
   - **Client ID** → `GOOGLE_IOS_CLIENT_ID`;
   - **iOS URL scheme** (the client id reversed, `com.googleusercontent.apps.…`) → `GOOGLE_REVERSED_CLIENT_ID`.
   Put both in `app/ios/Flutter/Google.xcconfig` (replace the `000000000000-placeholder` values; or put them in an untracked `app/ios/Flutter/Google.local.xcconfig`, which overrides it). This file is the **only** place for the iOS client id: the app reads it from Info.plist at run time. The two values must belong together (the scheme is the id reversed); if one is still a placeholder or they do not match, the iPhone simply does not offer Google (instead of the Google SDK crashing the app).
6. [ ] Supabase › **Authentication › Sign In / Providers › Google** › Enable:
   - **Client IDs**: `<WEB client id>,<iOS client id>` (comma-separated, **Web first**). Android tokens are issued for the Web client (the app passes it as `serverClientId`), so the Android client id is not needed here.
   - **Client Secret**: the Web client's secret.
   - **Skip nonce checks: OFF** (the app sends a nonce). Only if iPhone Google sign-in fails with "Passed nonce and nonce in id_token should either both exist or not", turn it ON.
   - Save.
7. [ ] `app/config/prod.json`: `"GOOGLE_WEB_CLIENT_ID": "<WEB client id>"` (the iOS id is not repeated here; step 5 covers it). Release builds hide the Google button when it is not set up; debug builds show it and explain.
8. [ ] Test on a real Android phone (`flutter run --dart-define-from-file=config/prod.json`), Profile › Sign in › **Continue with Google**: Profile then shows your name and Gmail address, and Supabase › Authentication › Users shows the same user id as before with a Google identity (not a new user).

---

## 1c. Sign in with Apple (Apple Developer, 20 minutes)

Apple requires "Sign in with Apple" on iPhone whenever Google sign-in is offered (App Store
guideline 4.8). The iOS project already has the capability (`app/ios/Runner/Runner.entitlements`).

1. [ ] https://developer.apple.com/account › **Certificates, IDs & Profiles › Identifiers** › your App ID (`tech.tracksync.kahani` or your final bundle id) › tick **Sign In with Apple** (Enable as a primary App ID) › Save. (Xcode's automatic signing then refreshes the provisioning profile; a **free** Apple ID cannot use this capability — see `docs/IOS_SETUP.md`.)
2. [ ] Native iPhone sign-in needs nothing else: Apple's ID token audience is the bundle id.
3. [ ] Optional (only for a future web/Android Apple button): **Identifiers › + › Services IDs**, e.g. `tech.tracksync.kahani.signin`, enable Sign In with Apple, primary App ID = yours, domain `<PROJECT_REF>.supabase.co`, return URL `https://<PROJECT_REF>.supabase.co/auth/v1/callback`.
4. [ ] **Required** (account deletion must revoke Apple sign-in, guideline 5.1.1(v)): **Keys › +**, tick Sign In with Apple, configure with your App ID, download the `.p8` once (keep it in your password manager), note the **Key ID** and your **Team ID** (Membership details). Put them in `supabase/functions/.env` (step 3): `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID` = your bundle id, `APPLE_PRIVATE_KEY` = the whole `.p8` file. The `delete-account` function signs its own short-lived client secret from it (nothing to renew). Only for the optional web flow: Supabase's Apple provider page has a generator for the 6-month client-secret JWT.
5. [ ] Supabase › **Authentication › Sign In / Providers › Apple** › Enable:
   - **Client IDs**: `tech.tracksync.kahani` (your bundle id; add the Services ID after a comma if you made one).
   - **Secret Key (for OAuth)**: the JWT from step 4, or leave empty for native-only.
   - Save.
6. [ ] Test on a real iPhone: Profile › Sign in › **Continue with Apple** (button shown first, above Google). Apple shares the name and e-mail only on the **first** sign-in; the app stores the name on the account. "Hide My Email" users without a shared name show as "Your account · Signed in with Apple".

---

## 2. Cloudflare R2 bucket and media Worker

You need a Cloudflare account with your domain added (the domain's DNS on Cloudflare).

```sh
cd backend/cloudflare
npm install
npx wrangler login
```

1. [ ] **Private bucket** (never turn on public access or the r2.dev URL):
   ```sh
   npx wrangler r2 bucket create kahani-media
   ```
2. [ ] **Workers & Pages › Plans › Workers Paid** ($5/month). The free plan stops video after about 190 daily viewers.
3. [ ] Edit `wrangler.toml`:
   - `MEDIA_BASE_URL = "https://media.yourdomain.com"`
   - `ADMIN_ORIGIN = "https://admin.yourdomain.com"` (your admin panel address from step 5)
   - un-comment `routes = [{ pattern = "media.yourdomain.com", custom_domain = true }]`.
     **No domain yet?** It works on the free `https://kahani-media.<account>.workers.dev` address (`workers_dev = true`). Cloudflare's edge cache is skipped there, so every video segment is read from R2: fine at launch (R2 reads are cheap and egress is free). Add a custom domain later for the edge cache.
4. [ ] Generate the token secret and give it to the Worker (keep the value, step 3 needs it too):
   ```sh
   openssl rand -base64 48          # copy the output into your password manager
   npx wrangler secret put MEDIA_TOKEN_SECRET     # paste it
   ```
5. [ ] Edit `r2-cors.json`: put your admin panel address in `"origins"`, then:
   ```sh
   npx wrangler r2 bucket cors set kahani-media --file r2-cors.json
   ```
6. [ ] Deploy: `npx wrangler deploy`. Check `https://media.yourdomain.com/healthz` shows `ok`.
7. [ ] **R2 › Manage R2 API Tokens › Create API token**: permission **Object Read & Write**, only bucket `kahani-media`. Copy the **Access Key ID**, **Secret Access Key** and your **Account ID** (R2 overview page, right side).
8. [ ] Optional but recommended: **Security › WAF › Rate limiting rules** on `media.yourdomain.com`: more than 600 requests in 10 s from one IP to `/k/*` → block 1 minute.

---

## 2b. Share-link page (Instagram → install → straight to that part, 20 minutes)

Why: a follower taps your link (`https://<share domain>/k482`) after Part 1 on Instagram,
but has no app yet. The store install loses the link, so without this they land on the
setup screens and never find Part 2. The small Worker in `backend/cloudflare-links/` shows
the story's poster and one button:

- **Android**: "Watch Part 2 in the app" opens the app if it is installed, otherwise Google
  Play with a hidden note (the *install referrer*, `kahani_code=K482`). The app reads it on
  first open and goes straight to that part, skipping setup.
- **iPhone**: the button copies a short marker (`kahani:K482`) and opens the App Store. On
  first open the app reads it once (iPhone shows "Kahani pasted from Safari" — expected),
  opens that part and clears the marker. Viewers who already had the app before are never
  asked.
- **Everyone**: the page shows the code, and the app's first screen (Interests) and Home
  (until something is watched) show **"Came from Instagram? Enter the code from the reel"**.

**Pick the share domain**: the domain in the app's `SHARE_BASE_URL` (ours: `kahani.tracksync.tech`; e.g. a
sub-domain like `go.yourdomain.com`). This Worker answers **every** path on it, so your website
(terms, privacy, delete-account pages) must be served from a **different** host, e.g.
`www.yourdomain.com`, and `TERMS_URL`, `PRIVACY_URL` and `ACCOUNT_DELETION_URL` must point there.
Optionally set `WEBSITE_URL` below to that other host so stray paths on the share domain
(e.g. `/privacy`) redirect to it. A `WEBSITE_URL` on the share domain itself is ignored.

```sh
cd backend/cloudflare-links
npm install
npx wrangler login          # skip if you did it in step 2
```

1. [ ] DNS: the share domain must be on Cloudflare (same account as step 2). Delete any old
   A/CNAME record for that exact name; `custom_domain = true` creates the record on deploy.
2. [ ] Edit `backend/cloudflare-links/wrangler.toml`:
   - un-comment `routes = [{ pattern = "<share domain>", custom_domain = true }]`
   - `CATALOG_URL = "https://media.yourdomain.com/catalog/v1.json"`
   - `ANDROID_PACKAGE` = your final app id (step 10.2; the same as `applicationId`)
   - `APP_STORE_URL`: empty until the App Store Connect app record exists. While it is empty,
     iPhone visitors see **"Open in the Kahani app"** (opens an installed app, e.g. TestFlight)
     and the code box ("search code K482 in the app"). Then set `https://apps.apple.com/app/id<digits>`
     (App Store Connect › App Information › **Apple ID**) and deploy again.
   - `PLAY_LIVE = "false"` while Android is only in the closed test (the Play listing is "item not
     found" for everyone else): Android visitors without the app see "Coming soon on Google Play"
     and no page shows a Play button. **Set `PLAY_LIVE = "true"` and deploy again the day Play
     production is approved** (step 10.8); until then share links never lead to a Play install.
   - `ANDROID_SHA256` and `IOS_APP_ID`: fill in later, in steps 10.7 and 11.7.
   - `WEBSITE_URL`: optional, your website on another host (see above).
3. [ ] Deploy: `npx wrangler deploy`. Check `https://<share domain>/healthz` shows `ok`, and
   `https://<share domain>/k482` (use a code that exists) shows the poster and title.
4. [ ] App settings (`app/config/prod.json`, step 9): `SHARE_BASE_URL` = `https://<share domain>`,
   `ANDROID_PACKAGE` (same as above), `APP_STORE_URL` (once known). The in-app Share button then
   creates links to this page.
5. [ ] Test the whole trip on a phone **without** Kahani installed, before launch:
   - Android: the install referrer only comes from Google Play installs, so use a testing
     track (step 10.1): open `https://<share domain>/k482` in Chrome or from an Instagram
     story link › tap the button › install from Play › Open. The app should open
     "You watched Part 1 on Instagram" for that part.
   - iPhone (once live, or with TestFlight: open the page and tap the button first, then
     install the TestFlight build): first open asks "Allow Paste" once, then that part opens.
   - Backup: on the first screen tap **Came from Instagram?** and type the code.
6. [ ] On Instagram: put `https://<share domain>/k482` in the story link sticker / bio link,
   and show the code (K482) in the reel and its caption.

---

## 3. Supabase Edge Functions and their secrets

```sh
cd backend
supabase login
supabase link --project-ref <PROJECT_REF>        # the id in your Supabase URL
cp supabase/functions/.env.example supabase/functions/.env
open -e supabase/functions/.env                  # fill it in (see below), save
```

1. [ ] Fill in `supabase/functions/.env`:
   - `MEDIA_TOKEN_SECRET` = the value from step 2.4 (exactly the same)
   - `MEDIA_BASE_URL` = `https://media.yourdomain.com`
   - `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` from step 2.7
   - `ALLOWED_ORIGINS` = `https://admin.yourdomain.com`
   - *Later update (not this release):* the free app uses none of the following ad and RevenueCat secrets. Leave existing values as they are and do not add new ones for this release.
   - `REVENUECAT_WEBHOOK_AUTH` = `Bearer ` + a new random secret (`openssl rand -base64 32`)
   - `ADMOB_AD_UNIT_IDS` = your **rewarded** ad unit numbers (step 6.3); leave for now and come back
   - keep `ADMOB_SSV_REQUIRED=true` and `REVENUECAT_ALLOW_SANDBOX=true` (permanently: Apple reviews every iPhone release with sandbox purchases; only TestFlight and sandbox Apple IDs can make them)
   - `AD_CLAIM_MIN_ACCOUNT_AGE_SEC=0` (instant ad unlocks; the daily cap `AD_CLAIMS_PER_DAY` stays).
     It only matters while `ADMOB_SSV_REQUIRED=false`: then a script with fresh anonymous accounts
     can claim ad parts without watching ads (the cap is per account). Keep SSV on; use `false`
     only as a short fallback.
   - `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID`, `APPLE_PRIVATE_KEY` from step 1c.4 (account deletion)
2. [ ] Upload the secrets and deploy all nine functions:
   ```sh
   supabase secrets set --env-file supabase/functions/.env
   supabase functions deploy
   ```
3. [ ] Check: Supabase › Edge Functions lists `video-token`, `publish-catalog`, `r2-upload-url`, `revenuecat-webhook`, `admob-ssv`, `delete-account` (Profile › Delete account), `merge-guest` (moves a guest's ad unlocks / Premium when someone signs in to an account they already had), `track` (the app's analytics: admin panel › **Analytics**), `hermes` (AI agents, step 8b).
   Analytics needs the `analytics_*` tables: if your database was set up before they existed, paste `backend/supabase/schema.sql` into the SQL Editor again (safe to re-run). Only daily counts are stored (no raw events), so it stays far below the 500 MB free-tier limit.
4. [ ] Whenever you change a value in `.env`, run `supabase secrets set --env-file supabase/functions/.env` again.

---

## 4. Automatic catalog refresh (REQUIRED, 5 minutes)

Scheduled episodes and shorts stay hidden from everyone (Premium included, there is no
early access) and only reach the app when the catalog is rebuilt after `publish_at`. The admin
panel rebuilds it after every save; this cron covers everything you schedule ahead (including
"NEW EP DAILY" series). It checks **every minute inside the database** (`catalog_publish_due()`,
free) and calls the `publish-catalog` function only when it has work: a scheduled part went
live, content changed since the last build (Hermes approvals, SQL edits, an admin tab closed
before its auto-publish), or the last publish is 6 hours old (refreshes view/like counts).
That is a handful of function calls a day instead of 43,200 a month. A part scheduled for 19:05
is still in the app by about 19:07 (cron + 60 s CDN cache): post the Instagram reel that points
to it a few minutes after its `publish_at`, never before.
(Already set up with an older version of this job, every minute, `*/15`, or one that sends
`Authorization: Bearer` with the Vault secret `kahani_service_role_key`? Paste the current `schema.sql`,
then run **steps 2 and 3** again: step 2 stores your `sb_secret_` key as `kahani_secret_key` (the old
service_role Bearer is refused once the project has a secret key), and the same job name replaces the
old job. Then delete the old secret: `delete from vault.secrets where name = 'kahani_service_role_key';`)

1. [ ] Supabase › **Database › Extensions**: enable **pg_cron** and **pg_net**.
2. [ ] **SQL Editor**, run once (paste your **secret key** `sb_secret_…` between the quotes; never the
   publishable key, and not the legacy service_role key):
   ```sql
   select vault.create_secret('<sb_secret_...>', 'kahani_secret_key');
   ```
   The cron sends it in the `apikey` header only: `sb_secret_` keys are not JWTs, so Supabase rejects
   them as `Authorization: Bearer`. (Rotated the key? `select vault.update_secret((select id from
   vault.secrets where name = 'kahani_secret_key'), '<new key>');`)
3. [ ] Run (replace `<PROJECT_REF>`):
   ```sql
   select cron.schedule('kahani-publish-catalog', '* * * * *', $cron$
     delete from public.catalog_publish_log where created_at < now() - interval '30 days';
     select net.http_post(
       url     := 'https://<PROJECT_REF>.supabase.co/functions/v1/publish-catalog',
       headers := jsonb_build_object(
                    'Content-Type', 'application/json',
                    'apikey', (select decrypted_secret from vault.decrypted_secrets
                               where name = 'kahani_secret_key')),
       body    := '{"trigger":"cron"}'::jsonb)
     where public.catalog_publish_due();
   $cron$);
   ```
   (The last line is what saves the calls: `schema.sql` must be pasted first, it adds
   `catalog_publish_due()`.)
4. [ ] After 2 minutes: `select status, return_message from cron.job_run_details order by start_time desc limit 3;` shows `succeeded`, and `https://media.yourdomain.com/catalog/v1.json` opens.
   A `1` in `return_message` (`1 row`) = it called `publish-catalog` that minute; `0` = nothing to do
   (normal most minutes). Right after a publish, `select public.catalog_publish_due();` returns `false`.
   `succeeded` only means the request was queued, not that the function accepted the key. Check the
   answers too: `select status_code, left(content::text, 120) from net._http_response order by created desc limit 3;`
   must show `200` (a `401` = the Vault secret is missing or not your `sb_secret_` key: redo step 2),
   and `select trigger, ok, created_at from public.catalog_publish_log order by created_at desc limit 3;`
   shows a fresh `cron` row with `ok = true`.
5. [ ] **Daily data cleanup (REQUIRED: the privacy policy promises it).** Make sure you have
   pasted the current `backend/supabase/schema.sql` (it adds `retention_cleanup()`), then run once:
   ```sql
   select cron.schedule('kahani-retention-cleanup', '30 21 * * *', $cron$
     select public.retention_cleanup()
   $cron$);
   ```
   Every day at 03:00 IST it deletes rewarded-ad confirmations (`admob_ssv_log`) older than
   30 days, and guest (anonymous) accounts with no sign of use for 12 months, with their
   data. It never deletes Google/Apple/e-mail/phone accounts, admins, or anyone with Premium
   or a store subscription still running. (A user's rewarded-ad rows also go at once when
   they delete their account.) No key or pg_net needed. Try it now: `select public.retention_cleanup();`
   returns e.g. `{"ssv_log_deleted": 0, "guests_deleted": 0}`. The day after, check:
   `select status, return_message, start_time from cron.job_run_details where jobid = (select jobid from cron.job where jobname = 'kahani-retention-cleanup') order by start_time desc limit 3;`
   shows `succeeded`.

---

## 5. Admin panel on Cloudflare Pages + your admin account

1. [ ] Cloudflare › **Workers & Pages › Create › Pages › Connect to Git**, pick the repository:
   - Root directory `admin`, build command `npm run build`, output directory `dist`
   - Environment variables (Production): `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` (the **publishable** key `sb_publishable_…`, never a secret key; Settings shows "Wrong key" if it is one), `VITE_MEDIA_BASE_URL` = `https://media.yourdomain.com`, `NODE_VERSION` = `20`
   - (No Git? `cd admin && cp .env.example .env.local`, fill it in, `npm install && npm run build && npx wrangler pages deploy dist --project-name kahani-admin`.)
2. [ ] Pages project › **Custom domains** › add `admin.yourdomain.com` (must match `ADMIN_ORIGIN`, `ALLOWED_ORIGINS` and `r2-cors.json`).
3. [ ] Recommended: **Zero Trust › Access** › protect `admin.yourdomain.com` with an e-mail allow-list.
4. [ ] Create your login: Supabase › **Authentication › Users › Add user** (your e-mail + a strong password).
5. [ ] Make yourself the owner: **SQL Editor** (put your e-mail):
   ```sql
   insert into public.admins (user_id, role)
   select id, 'owner' from auth.users where lower(email) = lower('you@example.com')
   on conflict (user_id) do update set role = 'owner';
   ```
6. [ ] Sign in at `https://admin.yourdomain.com`. **Settings** shows every item green (Supabase, functions, media Worker).
7. [ ] Editors: invite them in Supabase › Authentication › Users › Invite, then add them in the panel (Settings › Admins).

---

## 6. AdMob (ads) + server-side verification: Later update (not this release)

> Skip this step for the free launch. The free build has no ad SDK, and `app/ios/Flutter/AdMob.xcconfig` exists only after the [restoration patch](store/independent-audit/later/README.md) is applied.

1. [ ] https://admob.google.com › **Apps › Add app** twice (Android and iOS; "not published yet" is fine).
2. [ ] For each app create ad units: **Banner**, **Interstitial**, **Rewarded**, **Native advanced**. Copy every id (`ca-app-pub-…/…`).
3. [ ] **Rewarded ad unit › Server-side verification**: callback URL
   `https://<PROJECT_REF>.supabase.co/functions/v1/admob-ssv` › **Verify URL** › Save. Do it for the Android **and** the iOS rewarded unit.
4. [ ] Put both rewarded unit numbers (the digits after the `/`) in `ADMOB_AD_UNIT_IDS` in `supabase/functions/.env`, e.g. `ADMOB_AD_UNIT_IDS=1234567890,2345678901`, then `supabase secrets set --env-file supabase/functions/.env`. Without this list **no** rewarded ad unlocks anything (callbacks from other publishers' apps are refused).
5. [ ] App ids (with `~`): Android → `app/android/gradle.properties` `ADMOB_APP_ID=…`; iOS → `app/ios/Flutter/AdMob.xcconfig`.
   Release builds refuse Google's test ids on purpose (Android release fails without `ADMOB_APP_ID`; the app turns ads off while unit ids are still test ids).
6. [ ] Unit ids (with `/`) → `app/config/prod.json` (`ADMOB_*_ANDROID` / `_IOS`).
7. [ ] **Privacy & messaging**: create and publish the GDPR consent message (EEA/UK only). Do **not** create the IDFA (iOS) explainer message: the iPhone tracking question is OFF (`AppConfig.askIosTracking` in `app/lib/config.dart`; to turn it on, flip that and uncomment `NSUserTrackingUsageDescription` in `app/ios/Runner/Info.plist`, then add the IDFA message here).
8. [ ] Publish `app-ads.txt` on the website you list in the stores (AdMob › Apps › app-ads.txt shows the line).
9. [ ] Add your own phones as **test devices** (Settings › Test devices) so you never click your own ads. Closed testers get **live** ads: tell them "Ads are live. Please don't tap or replay ads to help us; it can get our ad account suspended." Never ask followers to "watch or tap ads to support us".

---

## 7. RevenueCat (Premium subscriptions) + webhook: Later update (not this release)

> Skip this step for the free launch. Create no subscriptions or in-app purchases and add no RevenueCat key to `app/config/prod.json`.

1. [ ] Create the subscriptions in both stores first (step 10.6 for Play; on the App Store create them for the later update's version, never v1.0): **yearly** and **monthly**, each with a **7-day free trial** offer.
2. [ ] https://app.revenuecat.com › new project › add the **Play Store** app (service-account JSON from Play Console) and the **App Store** app (App Store Connect API key / in-app purchase key).
3. [ ] **Entitlements**: create `premium`, attach all four products. **Offerings**: one default offering with the yearly and monthly packages.
4. [ ] **Integrations › Webhooks › Add**: URL `https://<PROJECT_REF>.supabase.co/functions/v1/revenuecat-webhook`, **Authorization header** = the exact `REVENUECAT_WEBHOOK_AUTH` value from step 3 (including `Bearer `). Environment: **Production and Sandbox**, and leave it that way. Apple's reviewers buy with sandbox accounts for every release; the function counts those because `REVENUECAT_ALLOW_SANDBOX=true`.
5. [ ] **Send test event**: RevenueCat shows 200.
6. [ ] Copy the **public SDK keys** (Project settings › API keys: `goog_…` and `appl_…`) into `app/config/prod.json` as `REVENUECAT_IOS_KEY` (and, only for the later Android Premium update, `REVENUECAT_ANDROID_KEY`; it stays empty in Android v1). Also create a **secret** API key (`sk_…`; when RevenueCat asks for the API version, choose **V1**: the functions call the v1 API, and a V2 key quietly fails) and set it as the function secret `REVENUECAT_SECRET_API_KEY` (step 3): it lets Premium work seconds after a purchase and lets account deletion remove the RevenueCat customer, as the privacy policy says. The app already calls `Purchases.logIn(<Supabase user id>)`, so purchases land on the right account.

---

## 8. Video packaging server (turns admin uploads into encrypted HLS)

Any always-on Linux machine with ffmpeg (a small VPS with 2 vCPUs / 4 GB, about $10–20/month).
It holds the Supabase secret key and the R2 keys, so do **not** run it on the machine where your Hermes
agents run (or at least use a separate OS user whose files the agent cannot read). Agents only need
their `kh_…` key (step 8b).

```sh
sudo apt update && sudo apt install -y ffmpeg python3 git
cd /opt && sudo git clone <your repository> kahani
cd /opt/kahani/backend/media
cp .env.example .env && nano .env     # SUPABASE_URL, SUPABASE_SECRET_KEY (sb_secret_…), R2_* , MEDIA_BASE_URL
set -a; . ./.env; set +a
python3 package_incoming.py --once    # "no queued job" = working
```

- [ ] Install it as a service (it restarts itself): follow **"Run it forever with systemd"** in `backend/media/worker_package.md`.
- [ ] Test: in the admin panel open an episode › upload a short mp4 › within a minute or two the job shows **done** and the preview plays.
- [ ] Limits (optional, in `.env`): `PACKAGER_MAX_INPUT_MB` (default 4096) and `PACKAGER_MAX_INPUT_SEC`
  (default 900). Bigger or longer uploads fail and are deleted instead of being encoded.
- [ ] Cloudflare › R2 › `kahani-media` › Settings › **Object lifecycle rules** › Add rule: prefix
  `incoming/`, **delete objects 2 days** after upload. Raw uploads that were never finished, cancelled
  or re-sent after packaging are removed automatically (a queued job older than 2 days then fails;
  upload it again).

---

## 8b. Hermes agents (optional, 10 minutes)

Lets your Hermes AI agents create drafts and upload videos for you. Everything they make
waits in **Review queue** for you. Full guide: `backend/hermes/README.md`.

1. [ ] On an existing project, paste `backend/supabase/schema.sql` into the **SQL Editor** again
   › **Run** (adds the agent keys table and its functions; safe to re-run). Do this **before** deploying.
2. [ ] Deploy the function (from the `backend` folder):
   ```sh
   supabase functions deploy hermes --no-verify-jwt
   ```
   The function checks its own `kh_…` agent keys, which are not Supabase logins, so Supabase's
   JWT check must be **off**. `supabase/config.toml` already says so (`[functions.hermes]
   verify_jwt = false`), so a plain `supabase functions deploy` from `backend/` does the same;
   the flag just makes sure. In Supabase › Edge Functions › `hermes` › Details, **Verify JWT**
   must show off. It uses the secrets from step 3 (`R2_*`, `MEDIA_BASE_URL`, `MEDIA_TOKEN_SECRET`,
   `ALLOWED_ORIGINS`), nothing new.
3. [ ] Admin panel › **Settings** › **Hermes agents** › **Create key**. Keep the default permissions
   (Read catalog, Prepare drafts, Upload media), copy the key once, click **Test connection** (it
   should say "Connected").
4. [ ] Put the key in the Hermes computer's private `~/.hermes/.env` as `KAHANI_AGENT_KEY` and add
   the `config.yaml` entry shown under "Connect Hermes with MCP". Check with `hermes mcp test kahani`.
5. [ ] Give the agent `docs/VIDEO_BOT_BRIEF.md`. The agent computer needs **only** `KAHANI_API_URL` and
   `KAHANI_AGENT_KEY`. Never put `SUPABASE_SECRET_KEY` (or the legacy `SUPABASE_SERVICE_ROLE_KEY`) or any `R2_*` key there: those bypass agent
   permissions, review and revocation. `backend/hermes/publish_episode.py` needs them, so it is for
   the owner only.
6. [ ] Optional: `HERMES_MAX_UPLOAD_MB` (Edge Function secret, default 2048) caps one agent video.
   Agent upload links last 2 hours, and each key may have 3 open uploads and 10 unfinished jobs.

---

## 9. Build the app with real settings

1. [ ] `cp app/config/example.json app/config/prod.json` and fill in: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_…`), `MEDIA_BASE_URL` = `https://media.yourdomain.com`, `GOOGLE_WEB_CLIENT_ID` (step 1b; the iOS client id lives in `Google.xcconfig`), `SHARE_BASE_URL`, `ANDROID_PACKAGE` and `APP_STORE_URL` (step 2b), `SUPPORT_EMAIL`, `TERMS_URL`, `PRIVACY_URL`. Keep `"PHONE_LOGIN": "false"` until SMS/DLT is ready. Keep `ADS_ENABLED` and `PREMIUM_ENABLED` at `"false"` and add no `ADMOB_…`, `ALLOW_TEST_ADS` or `REVENUECAT_…` key: `scripts/build_release.sh` refuses them. (`prod.json` holds only public values but is git-ignored anyway.)
   ```json
   "GOOGLE_WEB_CLIENT_ID": "1234567890-abc.apps.googleusercontent.com",
   "PHONE_LOGIN": "false",
   ```
2. [ ] Try it on a real phone: `cd app && flutter run --release --dart-define-from-file=config/prod.json`. Check: Home loads, an episode plays, every part of a series plays in order without any ad or purchase prompt, an app code opens its part, a download plays in flight mode, Google (and on iPhone Apple) sign-in shows your name in Profile, and after **Sign out** and signing in again your My List is still there. Then try **Profile › Delete account** with a throw-away account: you are a guest again and the user is gone from Supabase › Authentication › Users.

---

## 9b. Crash reports (Firebase Crashlytics, 20 minutes, recommended)

The app is ready for Crashlytics but it stays **off** until you add Firebase's two config files;
without them every build still works.

1. [ ] https://console.firebase.google.com › **Add project** (e.g. `kahani`). Google Analytics for Firebase: **off** (the app has its own analytics).
2. [ ] **Add app › Android**: package name = `applicationId` from `app/android/app/build.gradle.kts` (e.g. `tech.tracksync.kahani`). Download **`google-services.json`** and put it at `app/android/app/google-services.json`. Skip the "add the SDK" steps (already done).
3. [ ] **Add app › Apple (iOS)**: bundle id = the Runner bundle id in Xcode (e.g. `tech.tracksync.kahani`). Download **`GoogleService-Info.plist`** and put it at `app/ios/Runner/GoogleService-Info.plist` (no need to add it in Xcode: a build step copies it into the app). Skip the SDK steps.
4. [ ] Firebase › **Crashlytics** › enable it for both apps.
5. [ ] Build a **release** app (step 9; debug builds never send reports). Check: the build log on Android shows the `google-services` task, on iPhone the "Crashlytics dSYM Upload" step runs. Open the app, turn on **Profile › Share usage data** (crash reporting is off until then), close it and open it again; within a few minutes Firebase › Crashlytics shows the app as connected.
6. [ ] The two files hold only public ids; commit them or keep them out of Git, both are fine. Do not change anything else in the Firebase project (no Analytics, no Messaging needed).

To turn crash reports off again: delete the two files, or build with `--dart-define=CRASH_REPORTING=false`.

---

## 10. Google Play

1. [ ] Play Console account ($25 once). New **personal** accounts must run a **closed test with at least 12 testers opted in for 14 days in a row** before they can apply for production, and the identity, phone and Android device checks must show **verified**. Google often refuses production when testers didn't really use the app: follow Google Play → "Production access" in `docs/store/forms.md`. The free build shows no ads, so the pre-launch report can stay on.
2. [ ] Pick the app id **now** (can never change): `applicationId` in `app/android/app/build.gradle.kts`, e.g. `com.yourname.kahani`. App name: `android:label` in `app/android/app/src/main/AndroidManifest.xml` and `APP_NAME`. Replace the launcher icons (`app/android/app/src/main/res/mipmap-*`).
3. [ ] Upload key (once; back it up, losing it means a support ticket to Google):
   ```sh
   keytool -genkey -v -keystore ~/kahani-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   Create `app/android/key.properties` (git-ignored) with `storeFile`, `storePassword`, `keyAlias=upload`, `keyPassword`.
4. [ ] Build (obfuscated, R8-minified):
   ```sh
   cd app
   flutter build appbundle --release --obfuscate --split-debug-info=build/debug-info --dart-define-from-file=config/prod.json
   ```
   Upload `app/build/app/outputs/bundle/release/app-release.aab`. Keep `build/debug-info` for crash symbols.
5. [ ] Confirm the store listing (`docs/store/play-listing.md`) and real screenshots, Data safety (answers in `docs/store/forms.md` → "Google Play Data safety"), privacy policy, deletion link, account access and content rating. **Contains ads: No. Advertising ID: No.** No in-app products. Select **13–15**, **16–17** and **18 and over**. Review Families eligibility and local teen requirements. See `docs/store/forms.md`.
   **Account deletion** (Play policy for apps that let people create accounts): the app has it in-app (**Profile › Delete account**, deletes the account and all its data at once). Play also asks for a **web link** where people can request deletion without the app: publish a short page, e.g. `https://kahani.tracksync.tech/delete-account` (already live), that names the app and developer, says "Open Kahani › Profile › Delete account, or e-mail `SUPPORT_EMAIL` from the address of your Google/Apple account and we delete it within 7 days", lists what is deleted (account, My List, likes, progress, analytics record) and what is kept for a limited time (logs, backups, support e-mails; see the privacy policy section 7). Put that URL in Data safety › Data deletion. Handle such e-mails with Supabase › Authentication › Users › the user › **Delete user** (rows cascade).
   Then do step 1b.4 for the **Play App Signing** SHA-1 (shown once the first bundle is uploaded).
6. [ ] *Later update (not this release): the Android Premium update only. This version sells nothing.* **Monetize › Subscriptions**: create yearly + monthly with the 7-day trial (then step 7).
7. [ ] Recommended, App Links (share links open the app directly when it is installed, no page in between):
   - Play Console › Test and release › Setup › **App integrity** › App signing: copy the **SHA-256** of the
     *App signing key certificate* (and of the *Upload key certificate*). Put both, comma-separated, in
     `ANDROID_SHA256` in `backend/cloudflare-links/wrangler.toml` and `npx wrangler deploy` (step 2b).
     Check `https://<share domain>/.well-known/assetlinks.json` shows your package name.
   - Un-comment the App Link block in `app/android/app/src/main/AndroidManifest.xml` and put your share
     domain in `android:host`. Release an update.
   - Check on a phone: `adb shell pm get-app-links <your app id>` shows the domain as `verified`.
8. [ ] **The day Play production is approved:** set `PLAY_LIVE = "true"` in `backend/cloudflare-links/wrangler.toml`
   and `npx wrangler deploy` (step 2b). Check on an Android phone without Kahani that
   `https://<share domain>/k482` now shows the Google Play button. Until you do this, share links from Instagram
   never offer a Play install.

---

## 11. Apple App Store

1. [ ] Apple Developer Program ($99/year) and a Mac with Xcode.
2. [ ] Bundle id: Xcode › Runner › Signing & Capabilities › your team, `com.yourname.kahani`; create the same id in App Store Connect.
3. [ ] Replace the icon in `app/ios/Runner/Assets.xcassets/AppIcon.appiconset`.
4. [ ] Build and upload:
   ```sh
   cd app
   flutter build ipa --release --obfuscate --split-debug-info=build/debug-info --dart-define-from-file=config/prod.json
   ```
   Upload `app/build/ios/ipa/*.ipa` with the **Transporter** app.
5. [ ] In App Store Connect, confirm no in-app purchases or subscriptions are attached to this version and the price is Free. Verify review access, screenshots and the App Privacy answers (`docs/store/forms.md` → "Apple App Privacy", matching `app/ios/Runner/PrivacyInfo.xcprivacy`) against the signed build and SDKs. Check the actual catalog for the age rating. Raise the rating only if needed for the Terms minimum of 13 and retain any higher result. Verify guest deletion and signed-in deletion with Apple revocation. Use the tested review notes from `docs/store/forms.md` → "Reviewer walkthrough", with a series that has 3+ Free parts in a row and a working app code. Check the Mac and Apple Vision Pro availability settings.
6. [ ] TestFlight with a few real users first.
7. [ ] Share links (step 2b):
   - As soon as the App Store Connect app record exists (its Apple ID is known before review), put its App Store address in `APP_STORE_URL` (in `backend/cloudflare-links/wrangler.toml`
     **and** `app/config/prod.json`) and deploy the Worker again.
   - Recommended, Universal Links (share links open the app directly when it is installed): developer.apple.com ›
     Identifiers › your App ID › tick **Associated Domains**; Xcode › Runner › Signing & Capabilities › **+ Capability ›
     Associated Domains** › add `applinks:<share domain>`. Set `IOS_APP_ID = "<Team ID>.<bundle id>"` in
     `backend/cloudflare-links/wrangler.toml` (Team ID: developer.apple.com › Membership details) and deploy.
     Check `https://<share domain>/.well-known/apple-app-site-association` shows that id.

---

## 12. Launch day (10,000 users) — checks the day before

- [ ] Supabase is on **Pro**, region Mumbai; Cloudflare **Workers Paid** is on.
- [ ] `https://media.yourdomain.com/healthz` → `ok`; `/catalog/v1.json` opens and shows your real episodes (no demo rows: `select count(*) from episodes where source = 'demo'` → 0).
- [ ] The cron ran in the last 2 minutes (step 4.4; `0 rows` most minutes is right). An episode scheduled for tomorrow appears in the app tomorrow without you pressing anything.
- [ ] The `kahani-retention-cleanup` job exists (step 4.5): `select jobname, schedule from cron.job;` lists it with `30 21 * * *`.
- [ ] Anonymous sign-ins ON and the per-IP limit raised (step 1.6). Manual linking ON; Google + Apple providers ON; Google consent screen **In production**; the **Play App Signing** SHA-1 has its own Android OAuth client (step 1b.4).
- [ ] *Later update (not this release):* `ADMOB_AD_UNIT_IDS` set, `ADMOB_SSV_REQUIRED=true`; watching a rewarded ad on a release build unlocks the episode and the next ad parts of the series (Supabase › Table Editor › `ad_unlocks` gets up to `AD_UNLOCK_EPISODES` (3) rows with `source = ssv`).
- [ ] *Later update (not this release):* RevenueCat webhook test event → 200; a sandbox purchase (TestFlight) **does** create an `entitlements` row, and an Exclusive part then plays. If it doesn't, check `REVENUECAT_ALLOW_SANDBOX=true` and the webhook environment (Production and Sandbox).
- [ ] Packaging service is running (`systemctl status kahani-packager`); no job stuck in `processing`.
- [ ] R2 bucket **public access: OFF**; opening a video URL without `?t=` gives 403.
- [ ] Share links: `https://<share domain>/<a real code>` shows the poster; on a phone without the app, the button leads to the store and the first open lands on that part (step 2b.5).
- [ ] Admin panel Dashboard: nothing important in "pending"; Today's pick set for the next days.
- [ ] Admin panel › **Analytics** shows today's daily active users after you turn on Profile › Share usage data in a release build (usage reporting is off by default; the app sends its numbers when it goes to the background, and every 5 minutes while open).
- [ ] Firebase › Crashlytics lists both apps (step 9b).
- [ ] Release builds only: `app/scripts/build_release.sh --check` passes (no ad, billing or RevenueCat setting), `--obfuscate` used.
- [ ] On the day, watch: Supabase › Reports (CPU < 70 %, Edge Function errors), Cloudflare › Workers › Metrics (errors, requests), Firebase › Crashlytics. If Supabase CPU stays above 80 %, upgrade compute (Database › Compute size) — it takes a minute.

---

## 13. What it costs

Monthly, in US dollars, from `docs/SCALING.md` (list prices; check the providers' pages before budgeting).

| Item | Before launch | ~10k daily users | ~100k daily users |
|---|---|---|---|
| Supabase Pro (+ Edge Functions, compute) | $25 | ~$40 | ~$250 + extra monthly-user fees |
| Cloudflare Workers Paid + R2 (no bandwidth fees) | $5 | ~$53 | ~$540 (~$370 optimised) |
| Cloudflare Pages (admin panel) | $0 | $0 | $0 |
| Packaging server (VPS with ffmpeg) | $10–20 | $10–20 | $20–40 |
| Google / Apple sign-in | $0 | $0 | $0 (SMS ~₹0.15–0.25 per OTP only if `PHONE_LOGIN` is turned on later) |
| RevenueCat | $0 | $0 up to $2,500 monthly revenue, then 1 % | 1 % of revenue |
| AdMob | $0 (Google pays you) | — | — |
| Google Play developer account | $25 once | — | — |
| Apple Developer Program | $99 / year | — | — |
| **Running total per month** | **≈ $40–50** | **≈ $105–115** | **≈ $800–850 + MAU fees** |

Store fees on subscriptions: Google and Apple keep 15 % (first $1M a year with the small-business programmes) of every Premium payment.

---

## If something goes wrong

| Symptom | Look at |
|---|---|
| App shows only old episodes | step 4 cron; admin panel › "Publish catalog" |
| Every video says "locked" | Supabase › Edge Functions › `video-token` logs; `MEDIA_TOKEN_SECRET` identical in Cloudflare and Supabase |
| Video does not start, Worker returns 403 `bad_signature` | the two `MEDIA_TOKEN_SECRET` values differ |
| Rewarded ad never unlocks | `ADMOB_AD_UNIT_IDS`, SSV URL on **both** rewarded units, `admob-ssv` logs (`ignored: ad_unit` = wrong id) |
| Premium bought but not active | RevenueCat › webhook deliveries; app user id must be the Supabase user id |
| Google button missing (release) or "isn't set up yet" (debug) | `GOOGLE_WEB_CLIENT_ID` missing from `prod.json`; on iPhone also `Google.xcconfig` still has placeholders, or `GOOGLE_IOS_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID` do not belong to the same client (step 1b.5) |
| Delete account: "Couldn't delete your account" | `delete-account` deployed? Its logs; `Apple authorization not revoked (not_configured)` = Apple secrets from step 1c.4 missing (the account is still deleted) |
| Google sign-in fails only for Play Store installs | the Play App Signing SHA-1 has no Android OAuth client (step 1b.4) |
| Google/Apple sign-in fails after the sheet closes | Supabase › Logs › Auth: `Unacceptable audience` = client id missing from the provider's **Client IDs**; `nonce` errors = step 1b.6 |
| Admin upload stuck on "packaging" | `journalctl -u kahani-packager -f` on the server; stuck jobs are re-queued automatically after 1 hour |
