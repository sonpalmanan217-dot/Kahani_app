# Kahani launch checklist (owner steps)

Everything that only **you** can do, in the order to do it. Each step says where to click
and what to paste. Tick the boxes as you go. Plan **one to two days** for steps 1–9 and
**one to three weeks** for the store reviews (steps 10–11).

You will collect a few secret values on the way. Keep them in a password manager
(1Password, Bitwarden, Google Password Manager). **Never** paste a secret into the app,
the admin panel's `.env`, a chat or a Git commit. The project's `.gitignore` already
keeps `.env` files out of Git; do not remove it.

| Secret | Where it comes from | Where it goes |
|---|---|---|
| Supabase **service role key** | Supabase › Project Settings › API keys | Supabase function secrets (automatic), packaging server `.env`, the cron (Vault) |
| `MEDIA_TOKEN_SECRET` | you generate it (step 3.3) | Cloudflare Worker secret **and** Supabase function secret (same value) |
| R2 access key id + secret | Cloudflare › R2 › Manage API tokens | Supabase function secrets, packaging server `.env` |
| `REVENUECAT_WEBHOOK_AUTH` | you generate it (step 7.4) | Supabase function secret **and** RevenueCat webhook settings |
| Android upload keystore + passwords | you generate it (step 10.3) | your computer only (`app/android/key.properties`) |

Public values (fine to put in the app and admin panel): Supabase URL, Supabase **anon**
key, media domain, AdMob ids, RevenueCat **public SDK** keys.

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
3. [ ] **SQL Editor › New query** › paste the whole of `backend/supabase/schema.sql` › **Run**. It is safe to run again later (it upgrades in place).
4. [ ] Optional, for testing only: paste `backend/supabase/seed.sql` › **Run** (demo stories). Delete demo rows before launch (the commands are at the top of `seed.sql`).
5. [ ] **Authentication › Sign In / Providers**:
   - [ ] **Allow anonymous sign-ins: ON** (every phone gets a user id for tokens and limits).
   - [ ] **Phone: ON**, connect an SMS provider (MSG91, Twilio, Vonage…). Indian DLT registration of the sender id and template is required by Indian telecom rules; your SMS provider walks you through it.
   - [ ] **Email: ON** (only the admin panel uses e-mail sign-in).
6. [ ] **Authentication › Rate Limits**: raise **anonymous sign-ins per hour per IP** to about **2,000** (many Indian mobile users share one IP through Jio/Airtel). Raise **SMS per hour** to what your SMS budget allows.
7. [ ] **Authentication › URL Configuration**: Site URL = your admin panel address (step 5), e.g. `https://admin.yourdomain.com`.
8. [ ] **Project Settings › API**: copy the **Project URL**, the **anon public** key and the **service_role** key (secret!).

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
     **A custom domain is required**: the edge cache that makes video cheap does not work on `*.workers.dev` (that is why `workers_dev = false`).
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
   - `REVENUECAT_WEBHOOK_AUTH` = `Bearer ` + a new random secret (`openssl rand -base64 32`)
   - `ADMOB_AD_UNIT_IDS` = your **rewarded** ad unit numbers (step 6.3); leave for now and come back
   - keep `ADMOB_SSV_REQUIRED=true` and `REVENUECAT_ALLOW_SANDBOX=false`
2. [ ] Upload the secrets and deploy all five functions:
   ```sh
   supabase secrets set --env-file supabase/functions/.env
   supabase functions deploy
   ```
3. [ ] Check: Supabase › Edge Functions lists `video-token`, `publish-catalog`, `r2-upload-url`, `revenuecat-webhook`, `admob-ssv`.
4. [ ] Whenever you change a value in `.env`, run `supabase secrets set --env-file supabase/functions/.env` again.

---

## 4. Automatic catalog refresh (REQUIRED, 5 minutes)

Scheduled episodes and shorts only reach the app when the catalog is rebuilt. The admin
panel rebuilds it after every save; this cron rebuilds it every 15 minutes for everything
you schedule ahead (including "NEW EP DAILY" series).

1. [ ] Supabase › **Database › Extensions**: enable **pg_cron** and **pg_net**.
2. [ ] **SQL Editor**, run once (paste your service role key between the quotes):
   ```sql
   select vault.create_secret('<SERVICE_ROLE_KEY>', 'kahani_service_role_key');
   ```
3. [ ] Run (replace `<PROJECT_REF>`):
   ```sql
   select cron.schedule('kahani-publish-catalog', '*/15 * * * *', $cron$
     select net.http_post(
       url     := 'https://<PROJECT_REF>.supabase.co/functions/v1/publish-catalog',
       headers := jsonb_build_object(
                    'Content-Type', 'application/json',
                    'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets
                                                    where name = 'kahani_service_role_key')),
       body    := '{"trigger":"cron"}'::jsonb)
   $cron$);
   ```
4. [ ] After 15 minutes: `select status, return_message from cron.job_run_details order by start_time desc limit 3;` shows `succeeded`, and `https://media.yourdomain.com/catalog/v1.json` opens.

---

## 5. Admin panel on Cloudflare Pages + your admin account

1. [ ] Cloudflare › **Workers & Pages › Create › Pages › Connect to Git**, pick the repository:
   - Root directory `admin`, build command `npm run build`, output directory `dist`
   - Environment variables (Production): `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` (the **anon** key, never the service key), `VITE_MEDIA_BASE_URL` = `https://media.yourdomain.com`, `NODE_VERSION` = `20`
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

## 6. AdMob (ads) + server-side verification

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
9. [ ] Add your own phones as **test devices** (Settings › Test devices) so you never click your own ads.

---

## 7. RevenueCat (Premium subscriptions) + webhook

1. [ ] Create the subscriptions in both stores first (step 10.6 and 11.5): **yearly** and **monthly**, each with a **7-day free trial** offer.
2. [ ] https://app.revenuecat.com › new project › add the **Play Store** app (service-account JSON from Play Console) and the **App Store** app (App Store Connect API key / in-app purchase key).
3. [ ] **Entitlements**: create `premium`, attach all four products. **Offerings**: one default offering with the yearly and monthly packages.
4. [ ] **Integrations › Webhooks › Add**: URL `https://<PROJECT_REF>.supabase.co/functions/v1/revenuecat-webhook`, **Authorization header** = the exact `REVENUECAT_WEBHOOK_AUTH` value from step 3 (including `Bearer `). Environment: **Production only** (sandbox events are also ignored by the function).
5. [ ] **Send test event**: RevenueCat shows 200.
6. [ ] Copy the **public SDK keys** (Project settings › API keys: `goog_…` and `appl_…`) into `app/config/prod.json` as `REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`. The app already calls `Purchases.logIn(<Supabase user id>)`, so purchases land on the right account.

---

## 8. Video packaging server (turns admin uploads into encrypted HLS)

Any always-on Linux machine with ffmpeg (the Hermes server, or a small VPS with 2 vCPUs / 4 GB, about $10–20/month).

```sh
sudo apt update && sudo apt install -y ffmpeg python3 git
cd /opt && sudo git clone <your repository> kahani
cd /opt/kahani/backend/media
cp .env.example .env && nano .env     # SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, R2_* , MEDIA_BASE_URL
set -a; . ./.env; set +a
python3 package_incoming.py --once    # "no queued job" = working
```

- [ ] Install it as a service (it restarts itself): follow **"Run it forever with systemd"** in `backend/media/worker_package.md`.
- [ ] Test: in the admin panel open an episode › upload a short mp4 › within a minute or two the job shows **done** and the preview plays.

---

## 9. Build the app with real settings

1. [ ] `cp app/config/example.json app/config/prod.json` and fill in: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `MEDIA_BASE_URL` = `https://media.yourdomain.com`, AdMob unit ids, RevenueCat keys, `SHARE_BASE_URL`, `SUPPORT_EMAIL`, `TERMS_URL`, `PRIVACY_URL`. (`prod.json` holds only public values but is git-ignored anyway.)
2. [ ] Try it on a real phone: `cd app && flutter run --release --dart-define-from-file=config/prod.json`. Check: Home loads, an episode plays, a locked episode unlocks after a rewarded ad, Premium purchase works with a **test account**, a download plays in flight mode.

---

## 10. Google Play

1. [ ] Play Console account ($25 once). New **personal** accounts must run a **closed test with 12 testers for 14 days** before production: start this early.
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
5. [ ] Store listing, screenshots (`screenshots/`), **Data safety** (ads, purchases, device id, optional phone number), **Ads: yes**, content rating, target audience (not for children), privacy policy URL.
6. [ ] **Monetize › Subscriptions**: create yearly + monthly with the 7-day trial (then step 7).
7. [ ] Optional App Links for `https://yourdomain.com/k482`: host `/.well-known/assetlinks.json` and un-comment the App Link block in `AndroidManifest.xml`.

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
5. [ ] App Store Connect: **Subscriptions** (one group, yearly + monthly, 7-day free trial), privacy "nutrition label" (ads without tracking while `askIosTracking` is off, purchases, optional phone), screenshots, review note: "Sign-in is optional; Premium can be tested with the sandbox account …".
6. [ ] TestFlight with a few real users first.
7. [ ] Optional universal links: Associated Domains `applinks:yourdomain.com` + host `apple-app-site-association`.

---

## 12. Launch day (10,000 users) — checks the day before

- [ ] Supabase is on **Pro**, region Mumbai; Cloudflare **Workers Paid** is on.
- [ ] `https://media.yourdomain.com/healthz` → `ok`; `/catalog/v1.json` opens and shows your real episodes (no demo rows: `select count(*) from episodes where source = 'demo'` → 0).
- [ ] The cron ran in the last 15 minutes (step 4.4). An episode scheduled for tomorrow appears in the app tomorrow without you pressing anything.
- [ ] Anonymous sign-ins ON and the per-IP limit raised (step 1.6). SMS provider has credit for launch-day OTPs.
- [ ] `ADMOB_AD_UNIT_IDS` set, `ADMOB_SSV_REQUIRED=true`; watching a rewarded ad on a release build unlocks the episode (Supabase › Table Editor › `ad_unlocks` gets a row with `source = ssv`).
- [ ] RevenueCat webhook test event → 200; a sandbox purchase does **not** create an `entitlements` row (expected), a real one does.
- [ ] Packaging service is running (`systemctl status kahani-packager`); no job stuck in `processing`.
- [ ] R2 bucket **public access: OFF**; opening a video URL without `?t=` gives 403.
- [ ] Admin panel Dashboard: nothing important in "pending"; Today's pick set for the next days.
- [ ] Release builds only: no Google **test** ad ids, `--obfuscate` used.
- [ ] On the day, watch: Supabase › Reports (CPU < 70 %, Edge Function errors), Cloudflare › Workers › Metrics (errors, requests), RevenueCat › Overview, AdMob › Reports. If Supabase CPU stays above 80 %, upgrade compute (Database › Compute size) — it takes a minute.

---

## 13. What it costs

Monthly, in US dollars, from `docs/SCALING.md` (list prices; check the providers' pages before budgeting).

| Item | Before launch | ~10k daily users | ~100k daily users |
|---|---|---|---|
| Supabase Pro (+ Edge Functions, compute) | $25 | ~$40 | ~$250 + extra monthly-user fees |
| Cloudflare Workers Paid + R2 (no bandwidth fees) | $5 | ~$53 | ~$540 (~$370 optimised) |
| Cloudflare Pages (admin panel) | $0 | $0 | $0 |
| Packaging server (VPS with ffmpeg) | $10–20 | $10–20 | $20–40 |
| SMS for phone sign-in (India, ~₹0.15–0.25 per OTP) | ~$0 | depends on sign-ins | depends on sign-ins |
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
| Admin upload stuck on "packaging" | `journalctl -u kahani-packager -f` on the server; stuck jobs are re-queued automatically after 1 hour |
