# Kahani legal pages: how to publish them

> The Cloudflare share-link Worker serves https://kahani.tracksync.tech/privacy, /terms, /delete-account and /support.
> Editing the source files updates only the next local build. Build and test them in `backend/cloudflare-links` with `npm run build:legal` and `npm test`. After review and authorised publication, run `python3 docs/store/independent-audit/check_public.py` from the repository root to compare the live pages.

There are four pages in this folder, written for both stores:

- `privacy-policy.md`: Privacy Policy (Play Console, App Store Connect, inside the app)
- `terms-of-service.md`: Terms of Service (inside the app, App Store description)
- `delete-account.md`: account deletion page (Play Console › Data safety)
- `support.md`: support page (App Store Connect › Support URL)

The [previous publication](../store/independent-audit/verification-2026-12-15.md) still describes advertising and iPhone subscriptions. The four free-release drafts in this folder are local. Confirm the publishers, actual operator, privacy responsibilities and support contact with Manan before authorizing publication. The prior database region check found Mumbai.

The intended audience is teens and adults aged 13 and over. Before offering access to teens in India, have the publishers review age-appropriate content, the applicability and timing of parental consent rules, guest processing, service providers and optional analytics. A viewer's declaration does not establish parental permission. Verify the named publishers, contact and grievance details, effective date and applicable terms before publishing.

---

## Where each link goes

The builder fills in the links and fails if a `[PLACEHOLDER]` is left. Verify all four public URLs once the reviewed copy has been published.

| Page | Live URL | Used in |
|---|---|---|
| Privacy Policy | https://kahani.tracksync.tech/privacy | Play › App content › Privacy policy; App Store Connect › App Privacy; the app (`PRIVACY_URL`) |
| Terms of Service | https://kahani.tracksync.tech/terms | App Store description (last lines); the app (`TERMS_URL`) |
| Delete account | https://kahani.tracksync.tech/delete-account | Play › Data safety › Delete account URL |
| Support | https://kahani.tracksync.tech/support | App Store Connect › Support URL |
| Home page | https://kahani.tracksync.tech | Play Website and App Store Marketing URL |

Support e-mail everywhere: `hello@tracksync.dev`. The app's `app/config/prod.json` already has these values.

## Store answers

**Don't take console answers from this file.** The Data safety and App Privacy answer table (worked out from the
code, the iPhone privacy manifest and the privacy policy) is in `docs/store/forms.md` → "Play Data safety and Apple
App Privacy". Content rating, age rating, reviewer walkthrough, countries and account access are in the other sections
of that file, with listing texts in `docs/store/play-listing.md` and `docs/store/appstore-listing.md`. Earlier versions of this file had answers
(for example "mild horror", "search history: yes", "purchase history" on Android) that are wrong for v1.

Notes that still apply:

- The App Store draft includes the Terms and Privacy links. Verify both on the physical release device.
- **Play deletion page:** Google checks that the page names the app and the developer exactly as on the store listing. The page names **Kahani** and **Het Saraiya** (and Jay Sohagiya for the App Store).
- **Google OAuth consent screen:** home page `https://kahani.tracksync.tech`, privacy `https://kahani.tracksync.tech/privacy`, terms `https://kahani.tracksync.tech/terms`. Keep the consent screen to basic scopes (name, e-mail), which do not need verification.

---

## Production retention checks

- [ ] **Supabase Auth audit logs.** The cleanup function includes a 90-day cutoff. It can skip this step if its database role lacks access. On 15 December the linked project had no audit rows older than 91 days. Confirm the effective logging settings and continued cleanup once users sign in.
- [x] **Daily cleanup.** Verified that `kahani-retention-cleanup` runs at 03:00 IST, succeeded on 15 December 2026 and had no failed runs recorded in the preceding seven days. The live function includes the 12-month guest and 30-day reward cutoffs. Test the effect on seeded records in an isolated environment.
- [ ] **Backups.** The pages say "up to 7 days". If you turn on Point-in-Time Recovery or a plan with longer backups, update privacy policy section 7 and the deletion page.

---

## Worth knowing (no change to the pages needed)

- The first-run agreement requires **I agree**. Usage statistics and Crashlytics require a separate opt-in in Profile. The app never reads the iPhone clipboard automatically. Review these changes in the built pages and confirm deployment before submitting.
- Verify the requester first. Follow the approved deletion procedure for guest or signed-in data, revoke Apple tokens where applicable and confirm the result, including retained exceptions and response deadlines.
- **Support promises:** reply within 2 working days; delete support e-mails within 12 months. A mail filter with a template reply for subjects containing "Grievance" or "Delete" covers the 24-hour grievance acknowledgement.
- **Grievance times:** acknowledge within 24 hours and resolve within 15 days. That meets the DPDP Rules (up to 90 days), the Consumer Protection (E-Commerce) Rules 2020 (48 hours / 1 month) and the IT Rules 2021 (24 hours / 15 days).
- **Local data after deletion or sign-out.** A successful in-app operation clears viewer activity, offline downloads and usage opt-in on this installation. An e-mail request cannot clear an offline device.
- **IT Rules 2021 (online curated content):** an app that offers a catalogue of video on demand may count as a "publisher of online curated content". That brings a content classification (U, U/A 7+, U/A 13+, U/A 16+, A) shown before each title, a grievance mechanism (already in the pages), a monthly grievance report and a notice to the Ministry of Information and Broadcasting within 30 days of launch. Check with a lawyer whether this applies to Kahani; the pages do not cover it yet.
- **Content complaints:** the Terms promise to take a video out of the app while a complaint about unlawful or religiously offensive content is checked. The checklist for that is in `docs/CONTENT_CONTRACT.md` ("Content rules").
- **If you change the app:** switching on phone sign-in means naming the SMS provider in privacy policy section 6 and adding phone number to sections 3b and 7 and to both store questionnaires.
- This is not legal advice. If Kahani grows, have a lawyer review these pages.
