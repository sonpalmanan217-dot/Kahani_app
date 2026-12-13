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

## Step 1. Fill in the placeholders

Only these are left. Use find-and-replace in each file:

| Placeholder | Replace with | Files |
|---|---|---|
| `hello@tracksync.dev` | your support Gmail address, e.g. `kahani.help@gmail.com` | all four |
| `https://kahani.tracksync.tech` | your share-link Worker address, e.g. `https://kahani-links.<your-subdomain>.workers.dev` | privacy policy (section 6) |
| `https://kahani.tracksync.tech/privacy` | the Privacy Policy page link (step 2) | support |
| `https://kahani.tracksync.tech/terms` | the Terms of Service page link (step 2) | support |
| `https://kahani.tracksync.tech/delete-account` | the Delete Account page link (step 2) | privacy policy (section 11), support |

You only know the three page links after you publish. So: fill in `hello@tracksync.dev` and `https://kahani.tracksync.tech`, publish, copy the links, replace the last three, and publish again.

Check you got them all: search each page for `[` before publishing. Nothing in square brackets should be left.

---

## Step 2. Create a free Google Site (4 pages)

1. Go to **https://sites.google.com**, sign in with the Gmail account you use for Kahani, and click **Blank site** (the + tile).
2. Name the site **Kahani** (top left). Set the site title to **Kahani**.
3. In the right panel, open **Pages** and add four pages (+ › New page), with exactly these names (the name becomes the link):
   - `Privacy Policy`
   - `Terms of Service`
   - `Delete Account`
   - `Support`

   Make **Support** the home page (⋮ next to the page › Set as homepage) and delete the default "Home" page.
4. For each page: click **Insert › Text box** and paste the matching file (see "How to paste Markdown" below). Leave out the first line (the `#` title) if the page title already shows it.
5. Click **Publish** (top right). Choose a web address, e.g. `kahani-app`. Under "Who can view my site", choose **Anyone** (public). Click **Publish**.
6. Open the published site in a private (incognito) browser window and check that every page opens without signing in.
7. Copy each page's link. It looks like:
   - `https://sites.google.com/view/kahani-app/privacy-policy` → `PRIVACY_URL`
   - `https://sites.google.com/view/kahani-app/terms-of-service` → `TERMS_URL`
   - `https://sites.google.com/view/kahani-app/delete-account` → `ACCOUNT_DELETION_URL`
   - `https://sites.google.com/view/kahani-app/support` (or the site's home link) → Support URL
8. Put the three links into the Support page and the privacy policy (step 1), then click **Publish** again.

Whenever you edit a page, click **Publish** again.

### How to paste Markdown into Google Sites

Google Sites does not understand Markdown symbols (`#`, `**`). Paste the **formatted** text instead:

- **Easiest:** open the file in VS Code with Markdown preview (Cmd+Shift+V), or on GitHub. Select the rendered text, copy, and paste into the Sites text box. Headings, bold text, lists and links are kept.
- **Or via Google Docs:** in a new Google Doc, turn on **Tools › Preferences › Enable Markdown**, then use **Edit › Paste from Markdown**. Copy from the Doc and paste into Sites.

After pasting, check that links still work and the headings look right.

Avoid PDFs and Google Docs links: Google Play wants a normal web page that anyone can open and that only you can edit.

---

## Step 3. Put the links into the app

1. If `app/config/prod.json` does not exist yet: `cp app/config/example.json app/config/prod.json`.
2. Set these keys:

   ```json
   "SUPPORT_EMAIL": "your-support@gmail.com",
   "TERMS_URL": "https://sites.google.com/view/kahani-app/terms-of-service",
   "PRIVACY_URL": "https://sites.google.com/view/kahani-app/privacy-policy",
   "SHARE_BASE_URL": "https://kahani-links.<your-subdomain>.workers.dev",
   ```

   **Required.** These three legal keys have no defaults. If one is empty or not a valid link, the app hides it: no Terms or Privacy link in Profile and on the Premium screen, and no Help & feedback. **Apple rejects subscription apps without Terms and Privacy links on the purchase screen**, and a release build prints a warning naming any missing key.
   Share links: `SHARE_BASE_URL=https://kahani.tracksync.tech` (set in app/config/prod.json; the share-link Worker is live there).
3. There is no `ACCOUNT_DELETION_URL` key in the app. That is fine: the app deletes accounts in-app (Profile › Delete account), and the stores only need the web link in their consoles.
4. Rebuild with `--dart-define-from-file=config/prod.json` (as in `docs/LAUNCH_CHECKLIST.md`, step 9). On a fresh install, check that:
   - the first screen shows "By continuing, you confirm you are 18 or older and agree to our Terms and Privacy Policy", and both words open the right pages;
   - **Profile › Terms of use**, **Profile › Privacy Policy** and **Profile › Help & feedback** open the right pages and address;
   - the Premium screen shows the Terms and Privacy links;
   - **Profile › Share usage data** is there and on by default.

---

## Step 4. Put the links into the stores

| Where | What to paste |
|---|---|
| Play Console › App content › **Privacy policy** | `PRIVACY_URL` |
| Play Console › App content › **Data safety** › Data deletion › **Delete account URL** | `ACCOUNT_DELETION_URL` |
| Play Console › Store settings › **Store listing contact details** | `hello@tracksync.dev`; website: Support link (optional) |
| App Store Connect › App Privacy › **Privacy Policy URL** | `PRIVACY_URL` |
| App Store Connect › version page › **Support URL** | Support link |
| App Store Connect › version page › **App Description** (last line) | `Terms of Use: <TERMS_URL>` |
| Google Cloud › OAuth consent screen (Google Sign-In) | home page = Support link, privacy = `PRIVACY_URL`, terms = `TERMS_URL` |

Notes:

- **Apple Terms of Use (guideline 3.1.2):** subscription apps need a Terms of Use link in the metadata. Put `Terms of Use: <TERMS_URL>` as the last line of the App Description. The Terms already include Apple's minimum terms (section 11). Alternatively paste the Terms into App Information › License Agreement, but the description line is simpler.
- **Play deletion page:** Google checks that the page names the app and the developer exactly as on the store listing. The page names **Kahani** and **Het Saraiya** (and Jay Sohagiya for the App Store).
- **App Store review note:** "Sign-in is optional. Account deletion: Profile › Delete account (after signing in). Usage statistics and crash reports can be turned off in Profile › Share usage data."
- **Google OAuth consent screen:** Google Sites links normally work. Keep the consent screen to basic scopes (name, e-mail), which do not need verification.

---

## Step 5. Google Play: Data safety answers

Answer to match the code. Include what the SDKs collect, not only our servers (see Google's Data safety guides for the **Google Mobile Ads SDK**, **Firebase Crashlytics** and **RevenueCat**).

**Overview questions**

- [ ] Does your app collect or share any of the required user data types? **Yes**
- [ ] Is all user data encrypted in transit? **Yes**
- [ ] Do you provide a way for users to request that their data is deleted? **Yes**. In-app (Profile › Delete account) and the Delete Account URL.
- [ ] Account creation: **Yes**, via Google or Apple sign-in (optional). Phone sign-in is off, so don't mention it.

**Data types** (collected = sent off the phone; shared = given to a third party for its own use. Supabase, Cloudflare, RevenueCat and Crashlytics are service providers, so their data is "collected", not "shared".)

| Data type | Collected | Shared | Required or optional | Purposes |
|---|---|---|---|---|
| Personal info › **Name** | [ ] Yes | No | Optional (sign-in) | Account management, App functionality |
| Personal info › **Email address** | [ ] Yes | No | Optional (sign-in, support e-mail) | Account management, App functionality, Developer communications |
| Personal info › **User IDs** | [ ] Yes | No | Required (guest ID) | App functionality, Analytics, Fraud prevention/security, Account management |
| Financial info › **Purchase history** | [ ] Yes | No | Optional (Premium) | App functionality |
| Location › **Approximate location** | [ ] Yes (AdMob, from IP) | [ ] Yes (Google, advertising) | Required | Advertising or marketing, Analytics, Fraud prevention |
| App activity › **App interactions** | [ ] Yes (our analytics, My List/likes/progress, AdMob) | [ ] Yes (AdMob) | Required (AdMob); analytics can be turned off | App functionality, Analytics, Advertising or marketing |
| App activity › **In-app search history** | [ ] Yes (app codes searched, as analytics) | No | Optional (Share usage data) | Analytics |
| App info and performance › **Crash logs** | [ ] Yes (Crashlytics) | No | Optional (Share usage data) | Analytics, App functionality |
| App info and performance › **Diagnostics** | [ ] Yes (Crashlytics, AdMob) | [ ] Yes (AdMob) | Required | Analytics, Advertising or marketing, Fraud prevention |
| Device or other IDs | [ ] Yes (advertising ID, app set ID, Crashlytics installation ID) | [ ] Yes (AdMob) | Required | Advertising or marketing, Analytics, Fraud prevention |

**Not collected:** phone number, address, other personal info, payment info, credit info, precise location, web browsing, messages, photos or videos, audio, health and fitness, contacts, calendar, files and docs, installed apps.

Also in Play Console › App content:

- [ ] **Ads:** Yes, the app contains ads.
- [ ] **App access:** All functionality is available without special access (sign-in is optional, with Google or Apple).
- [ ] **Target audience and content:** select **18 and over only**. Do not tick any younger age group. Answer **No** to "Could your app unintentionally appeal to children?" only if the store listing, icon and screenshots are clearly adult (no cartoons or kid themes).
- [ ] **Content rating (IARC questionnaire):** category **Entertainment**. Answer honestly: no sexual content or nudity; romance without explicit content; mild horror and fear themes (yes, mild); no realistic violence beyond what your stories actually show; no gambling; no drugs; users cannot talk to each other; the app shows ads; digital purchases (Premium). Expect about **Teen / PEGI 12 / 12+**, which is fine: the content rating describes the content, while the target audience (18+) says who the app is for.
- [ ] **News app:** No. **Government app:** No. **Financial features:** No. **Health:** No.

---

## Step 6. App Store Connect: App Privacy answers

- [ ] **Do you or your third-party partners collect data from this app?** Yes.
- [ ] **Tracking:** answer **No, we do not use data for tracking**. The app never shows the App Tracking Transparency prompt (`ASK_IOS_TRACKING` is off), so AdMob cannot use the IDFA. If you ever turn it on, this answer must change.

| Apple data type | Collected by | Linked to user | Used for tracking | Purposes |
|---|---|---|---|---|
| Contact Info › **Name** | sign-in (Apple/Google) | Yes | No | App Functionality |
| Contact Info › **Email Address** | sign-in, support e-mail | Yes | No | App Functionality |
| Identifiers › **User ID** | guest/account ID | Yes | No | App Functionality, Analytics |
| Identifiers › **Device ID** | AdMob (IDFV), Crashlytics installation ID | No | No | Third-Party Advertising, Analytics |
| Purchases › **Purchase History** | RevenueCat / App Store | Yes | No | App Functionality |
| Location › **Coarse Location** | AdMob (from IP) | No | No | Third-Party Advertising, Analytics |
| Usage Data › **Product Interaction** | our analytics, AdMob | Yes | No | App Functionality, Analytics, Third-Party Advertising |
| Usage Data › **Advertising Data** | AdMob | No | No | Third-Party Advertising |
| Search History | app codes searched (analytics) | Yes | No | Analytics |
| Diagnostics › **Crash Data** | Crashlytics | Yes | No | App Functionality, Analytics |
| Diagnostics › **Performance Data**, **Other Diagnostic Data** | AdMob, Crashlytics | No | No | Analytics, Third-Party Advertising |

**Not collected:** phone number, physical address, health, financial info (card/bank), precise location, sensitive info, contacts, user content (photos, audio, messages), browsing history, other data.

Follow Google's AdMob guide "Prepare for the App Store data disclosure requirements" if it lists more than the table above, and check the build's privacy report (Xcode › Product › Archive › Generate Privacy Report) matches these answers.

**Age rating (App Store):** answer the questionnaire honestly: mild/infrequent horror and fear themes, mild/infrequent mature or suggestive themes (romance), no sexual content or nudity, no gambling, no user-generated content or messaging, unrestricted web access No. Expect **12+ or 13+**. The pages explain that the store rating describes the content while the app is for 18+.

---

## Before you submit: one setting to check in Supabase

- [ ] **Supabase Auth audit logs.** Supabase can write each sign-in (with IP address) into the `auth.audit_log_entries` table in your database, and nothing deletes those rows. The pages promise sign-in logs are kept "typically up to 90 days". In Supabase › **Authentication** › audit log settings, turn off writing audit logs to the project database if the option is there. Otherwise delete old rows from time to time: `delete from auth.audit_log_entries where created_at < now() - interval '90 days';`
- [ ] **Daily clean-up is live.** The pages promise the 12-month guest clean-up and the 30-day rewarded-ad clean-up. Do `docs/LAUNCH_CHECKLIST.md` step 4.5 (paste `schema.sql`, run the `cron.schedule(...)` command), and redeploy `delete-account` and `admob-ssv`. Then run `select public.retention_cleanup();` once in the SQL Editor to confirm it works.
- [ ] **Backups.** The pages say "up to 7 days". If you turn on Point-in-Time Recovery or a plan with longer backups, update privacy policy section 7 and the deletion page.

---

## Worth knowing (no change to the pages needed)

- **Already fixed in the app:** the invite line no longer promises a reward ("Share Kahani with friends"); every new user sees the 18+ Terms and Privacy notice on the first screen (Interests, Instagram link, series link, or sign-in), and continuing records acceptance; Profile › Share usage data turns off our analytics and Crashlytics; legal links come only from `prod.json`.
- **Deletion requests by e-mail:** handle them in Supabase › Authentication › Users › the user › **Delete user**. All the user's rows go with it, including rewarded-ad confirmations and rate-limit counters (a database trigger does this). Reply within 7 days, as the pages promise.
- **RevenueCat:** deleting a Kahani account does not delete the RevenueCat customer. The pages say RevenueCat keeps purchase records, so nothing else is needed. If someone asks for it, delete them in RevenueCat › Customers › the user ID › Delete customer.
- **Support promises:** reply within 2 working days; delete support e-mails within 12 months. A Gmail filter with a template reply (Settings › Advanced › Templates) for subjects containing "Grievance" or "Delete" covers the 24-hour grievance acknowledgement.
- **Grievance times:** acknowledge within 24 hours and resolve within 15 days. That meets the DPDP Rules (up to 90 days), the Consumer Protection (E-Commerce) Rules 2020 (48 hours / 1 month) and the IT Rules 2021 (24 hours / 15 days).
- **Local data after deletion:** after Profile › Delete account, My List, likes, history and downloads stay on the phone (only the session is cleared). The pages say so.
- **IT Rules 2021 (online curated content):** an app that offers a catalogue of video on demand may count as a "publisher of online curated content". That brings a content classification (U, U/A 7+, U/A 13+, U/A 16+, A) shown before each title, a grievance mechanism (already in the pages) and a notice to the Ministry of Information and Broadcasting. Check whether this applies to Kahani; the pages do not cover it.
- **If you change the app:** switching on phone sign-in means naming the SMS provider in privacy policy section 6 and adding phone number to sections 3b and 7 and to both store questionnaires.
- This is not legal advice. If Kahani grows, have a lawyer review these pages.
