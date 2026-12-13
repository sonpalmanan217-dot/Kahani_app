# Kahani legal pages: how to publish them

> **Hosted on Cloudflare (no Google Sites needed).** These pages are built into the share-link
> Worker and live at https://kahani.tracksync.tech/privacy, /terms, /delete-account and /support.
> After editing a file here: `cd backend/cloudflare-links && npm run deploy`.


There are four pages in this folder, written for both stores:

- `privacy-policy.md`: Privacy Policy (Play Console, App Store Connect, inside the app)
- `terms-of-service.md`: Terms of Service (inside the app, App Store description)
- `delete-account.md`: account deletion page (Play Console › Data safety)
- `support.md`: support page (App Store Connect › Support URL)

They match what the app and backend do today, including the 18+ notice on the first screen, the **Profile › Share usage data** switch, the daily clean-up (guest accounts unused for 12 months, rewarded-ad confirmations after 30 days) and the Supabase region (Mumbai). If you change the app (for example switch on phone sign-in, add push notifications or another SDK), update the pages.

All decisions are already written in: publishers (Het Saraiya on Google Play, Jay Sohagiya on the App Store), Surat, Gujarat, India, Grievance Officer Jay Sohagiya, effective date 13 December 2026, Indian law and Surat courts, 18+ only.

---

## Where each link goes

The four pages are live. There is nothing to fill in and no Google Site to make: `npm run build:legal` fills in the
links and fails if any `[PLACEHOLDER]` is left.

| Page | Live URL | Used in |
|---|---|---|
| Privacy Policy | https://kahani.tracksync.tech/privacy | Play › App content › Privacy policy; App Store Connect › App Privacy; the app (`PRIVACY_URL`) |
| Terms of Service | https://kahani.tracksync.tech/terms | App Store description (last lines); the app (`TERMS_URL`) |
| Delete account | https://kahani.tracksync.tech/delete-account | Play › Data safety › Delete account URL |
| Support | https://kahani.tracksync.tech/support | App Store Connect › Support URL |
| Home page | https://kahani.tracksync.tech | Play Website and App Store Marketing URL (AdMob reads `app-ads.txt` from here) |

Support e-mail everywhere: `hello@tracksync.dev`. The app's `app/config/prod.json` already has these values.

## Store answers

**Don't take console answers from this file.** Data safety, App Privacy, content rating, age rating, review notes,
countries and trader status are all in `docs/store/forms.md` (worked out from the code), with listing texts in
`docs/store/play-listing.md` and `docs/store/appstore-listing.md`. Earlier versions of this file had answers
(for example "mild horror", "search history: yes", "purchase history" on Android) that are wrong for v1.

Notes that still apply:

- **Apple Terms of Use (guideline 3.1.2):** the App Store description ends with `Terms of Use: https://kahani.tracksync.tech/terms`. The Terms include Apple's minimum terms (section 11).
- **Play deletion page:** Google checks that the page names the app and the developer exactly as on the store listing. The page names **Kahani** and **Het Saraiya** (and Jay Sohagiya for the App Store).
- **Google OAuth consent screen:** home page `https://kahani.tracksync.tech`, privacy `https://kahani.tracksync.tech/privacy`, terms `https://kahani.tracksync.tech/terms`. Keep the consent screen to basic scopes (name, e-mail), which do not need verification.

---

## Before you submit: one setting to check in Supabase

- [ ] **Supabase Auth audit logs.** Supabase can write each sign-in (with IP address) into the `auth.audit_log_entries` table in your database, and nothing deletes those rows. The pages promise sign-in logs are kept "typically up to 90 days". In Supabase › **Authentication** › audit log settings, turn off writing audit logs to the project database if the option is there. Otherwise delete old rows from time to time: `delete from auth.audit_log_entries where created_at < now() - interval '90 days';`
- [ ] **Daily clean-up is live.** The pages promise the 12-month guest clean-up and the 30-day rewarded-ad clean-up. Do `docs/LAUNCH_CHECKLIST.md` step 4.5 (paste `schema.sql`, run the `cron.schedule(...)` command), and redeploy `delete-account` and `admob-ssv`. Then run `select public.retention_cleanup();` once in the SQL Editor to confirm it works.
- [ ] **Backups.** The pages say "up to 7 days". If you turn on Point-in-Time Recovery or a plan with longer backups, update privacy policy section 7 and the deletion page.

---

## Worth knowing (no change to the pages needed)

- **Already fixed in the app:** the invite line no longer promises a reward ("Share Kahani with friends"); every new user sees the 18+ Terms and Privacy notice on the first screen (Interests, Instagram link, series link, or sign-in), and continuing records acceptance; Profile › Share usage data turns off our analytics and Crashlytics; legal links come only from `prod.json`.
- **Deletion requests by e-mail:** handle them in Supabase › Authentication › Users › the user › **Delete user**. All the user's rows go with it, including rewarded-ad confirmations and rate-limit counters (a database trigger does this). Reply within 7 days, as the pages promise.
- **RevenueCat:** on iPhone a RevenueCat customer exists for every install (the app checks Premium at start-up). `delete-account` deletes it when the user has no running store subscription, but only if the `REVENUECAT_SECRET_API_KEY` function secret is set: set it, because the pages promise this. With a running subscription it is kept; when such a user e-mails later, delete them in RevenueCat › Customers › the user ID › Delete customer.
- **Support promises:** reply within 2 working days; delete support e-mails within 12 months. A mail filter with a template reply for subjects containing "Grievance", "Delete" or "Report an ad" covers the 24-hour grievance acknowledgement.
- **Grievance times:** acknowledge within 24 hours and resolve within 15 days. That meets the DPDP Rules (up to 90 days), the Consumer Protection (E-Commerce) Rules 2020 (48 hours / 1 month) and the IT Rules 2021 (24 hours / 15 days).
- **Local data after deletion:** after Profile › Delete account, My List, likes, history and downloads stay on the phone (only the session is cleared). The pages say so.
- **IT Rules 2021 (online curated content):** an app that offers a catalogue of video on demand may count as a "publisher of online curated content". That brings a content classification (U, U/A 7+, U/A 13+, U/A 16+, A) shown before each title, a grievance mechanism (already in the pages), a monthly grievance report and a notice to the Ministry of Information and Broadcasting within 30 days of launch. Check with a lawyer whether this applies to Kahani; the pages do not cover it yet.
- **Content complaints:** the Terms promise to take a video out of the app while a complaint about unlawful or religiously offensive content is checked. The checklist for that is in `docs/CONTENT_CONTRACT.md` ("Content rules").
- **If you change the app:** switching on phone sign-in means naming the SMS provider in privacy policy section 6 and adding phone number to sections 3b and 7 and to both store questionnaires.
- This is not legal advice. If Kahani grows, have a lawyer review these pages.
