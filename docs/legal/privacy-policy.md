# Kahani Privacy Policy

**Effective date:** 13 December 2026

This policy explains what information the Kahani app collects, why, who we share it with, how long we keep it, and the choices and rights you have. We have tried to keep it short and in plain English.

---

## 1. Who we are

Kahani is a short story video app. It is published on **Google Play by Het Saraiya** and on the **Apple App Store by Jay Sohagiya** (together "we", "us", "our"). Both are individuals based in **Surat, Gujarat, India**, and run the same app and the same servers together.

For the purposes of India's Digital Personal Data Protection Act, 2023 ("DPDP Act") we are the **Data Fiduciary**, and for users in the European Union or United Kingdom we are the **controller** of your personal data.

Contact: **hello@tracksync.dev**

---

## 2. The short version

- Kahani is for adults **aged 18 and over**.
- You can watch Kahani **without an account**. The app gives your phone a random guest ID so it can play videos, remember ad unlocks and Premium, and stop abuse.
- If you choose to **sign in with Google or Apple**, we receive your name and e-mail address so your list, likes and watch progress follow you to other phones.
- Free viewing is paid for by **ads from Google AdMob**. Google receives device and ad information (see section 3d).
- **Premium** is currently sold only in the iPhone app, through the Apple App Store. We never see your card or UPI details.
- We count app usage as **daily totals**. We do not use a third-party analytics SDK (such as Google Analytics), and we never sell your data. You can turn usage statistics and crash reports off in **Profile › Share usage data**.
- You can **delete your data** in the app at any time: Profile › Delete account (signed in) or Profile › Delete my data (guest).

---

## 3. What we collect

### a) When you just use the app (no sign-in)

- **Guest ID.** On first launch the app creates a random user ID (an anonymous account) with our backend provider, Supabase. It is not linked to your name, phone number or e-mail.
- **What you unlock and buy.** Which episodes you unlocked by watching a rewarded ad, and whether you have Premium and until when.
- **Usage events** (see section 3e), unless you turn off Share usage data.
- **Technical information needed to stream video**, such as your IP address, device type and app version. Our servers and our video network see these when your phone connects to them. Our sign-in provider also records the IP address and device information (user agent) of each sign-in session.
- **That you accepted our Terms and this policy**, and when. This is stored only on your phone.

### b) When you sign in (optional)

- **Google Sign-In:** your name, e-mail address and Google account ID. Google may also share a link to your profile photo; Kahani does not display or use it, but our sign-in provider stores it with your account.
- **Sign in with Apple:** your Apple account ID, your e-mail address (or a private relay address if you chose "Hide My Email") and, the first time only, your name if you choose to share it.

Kahani does not offer sign-in with a phone number. If we add it, we will update this policy first.

When you are signed in we also store **My List** (series you saved), **likes** (episodes and shorts you liked) and **watch progress** (where you stopped in each episode and which episodes you finished), so they are kept with your account and synced across phones.

### c) Purchases (Premium)

Premium is currently sold **only in the iPhone app**, and is billed by the **Apple App Store**. The Android app has no Premium and no purchases. (If we add Premium to Android, it will be billed by Google Play, and we will update this policy first.)

We use **RevenueCat** to check purchases. We and RevenueCat receive purchase details such as the product (monthly or yearly), store, purchase and expiry dates, trial status, and a transaction ID, linked to your Kahani user ID. **On iPhone, the app connects to RevenueCat each time it starts**, using your random Kahani user ID, to check whether you have Premium, even if you never buy anything. RevenueCat then also receives basic device and app information (such as operating system, app version, country and IP address). **We never receive your payment card, UPI or bank details.**

### d) Ads (Google AdMob and Google's consent tool)

Kahani shows ads from **Google AdMob**: ad breaks between episodes, a small banner on the Home screen, sponsored cards (for example in Shorts) and rewarded ads that unlock episodes. Premium members see no ads.

When ads load, Google collects information directly from your device, which can include:

- your device's **advertising ID** and **app set ID** (on Android; see below for iPhone),
- your **IP address**, which Google uses to estimate your **approximate location** (city or region level),
- device and app information (model, operating system, language, app version),
- how you interact with ads (views, taps, ads watched to the end),
- diagnostic information about how the ads performed.

Google uses this to show ads, measure them, limit how often you see the same ad, and prevent fraud. Outside the regions where consent is needed, ads may be **personalised** using your advertising ID unless you opt out on your phone (see below). Google may work with other ad technology companies to fill ad slots; in the EEA and UK they are listed in Google's consent form.

When you watch a **rewarded ad**, we pass your Kahani user ID and the episode you are unlocking to Google, and Google sends them back to our server to confirm that the ad was watched to the end. This is how unlocks are made secure.

**Consent:** before requesting ads, the app uses **Google's User Messaging Platform (UMP)** to ask for your consent where the law requires it (for example in the EEA, the UK and Switzerland). If you are in one of those regions you can change or withdraw your choice at any time in **Profile › Privacy settings**.

**iPhone:** Kahani does not ask for permission to track you across other companies' apps and websites, so Google cannot use your iPhone's advertising identifier (IDFA).

**Android:** you can reset or delete your advertising ID, or opt out of ad personalisation, in your phone's settings (usually **Settings › Google › Ads** or **Settings › Privacy › Ads**).

The Share usage data switch does not affect ads. Use Privacy settings or your phone's ad settings for ad choices, or Premium (iPhone app) for no ads.

### e) Usage analytics (our own, not a third-party SDK)

The app sends us short, batched events, each with your random user ID and the time, such as: app opened, an episode started or finished (series and part number), a story opened from an Instagram link or app code, an ad unlock, an ad break shown, the Premium screen viewed, a Premium purchase (monthly or yearly), a share (which app you shared to, such as WhatsApp), that an app code was used to open a story (not which code, and not what you typed in Search), and how the app was installed (see 3g).

On our server these events are **turned into daily totals and the raw events are not stored**. For each user ID we keep only one small record: the first and last day you were active, how the app was installed, and which of four steps you have reached (came from Instagram, watched a Part 2, unlocked with an ad, bought Premium).

If you turn off **Profile › Share usage data**, the app stops sending these events and deletes any events still waiting on your phone.

We also count **views and likes** of each episode, so we can show public view and like counts.

### f) Crash reports (Firebase Crashlytics)

**Firebase Crashlytics** (by Google) receives a crash report if the app crashes: what went wrong in the code, the device model, operating system and app version, a Firebase installation ID, and your random Kahani user ID. To measure how many sessions run without a crash, it also receives basic session events when the app opens or comes back to the screen (app version, operating system, device model, network type and the same installation ID). Crash reports and session events do not include your name, e-mail or phone number.

If you turn off **Profile › Share usage data**, crash reporting is switched off and unsent crash reports on your phone are deleted.

### g) Opening the right story after you install (install referrer / clipboard)

Many people find Kahani through a link in an Instagram story. To open the exact part you came for after installing, the app checks **once, on its very first launch**:

- **Android:** the **Google Play install referrer**, a short note Google Play passes to the app (for example `kahani_code=K482`).
- **iPhone:** the **clipboard**. Our link page copies the story's Kahani link (for example `https://kahani.tracksync.tech/k482`) before sending you to the App Store. The app reads the clipboard only if iPhone reports that it holds a web link, and only uses a Kahani share link (or an older marker such as `kahani:K482`). If it finds one, it opens that part and clears the clipboard. iPhone may ask whether to allow Kahani to paste, or show a "Kahani pasted from Safari" notice; if you don't allow it, nothing is read. **Anything else on your clipboard is ignored, left as it is, and is never stored or sent to us.**

This check only happens for new installs, never after an app update.

Only the type of install (`referrer`, `clipboard`, `code`, `link` or `organic`) is sent to us as part of analytics.

### h) Information you give us directly

If you e-mail us (for example through **Profile › Help & feedback**), we receive your e-mail address and whatever you write.

### i) Stored only on your phone

Some things stay on your phone and are **not sent to us**: the genres you picked during setup, your settings (autoplay, dark mode, Share usage data), your Recently watched list and streak, and your downloaded episodes. (When you play an episode, our servers do see that request, and they keep a short-lived per-episode counter linked to your user ID so a view is counted only once; see section 7.) Downloaded episodes stay encrypted inside the app. If you are not signed in, your My List, likes and progress also stay only on your phone. Your phone's own backup (Google backup on Android, iCloud on iPhone) may include these settings and lists; that backup is under your control, and we cannot see it. Your sign-in session and downloads are left out of backups.

### j) Things we do not collect

We do not collect your contacts, photos, precise GPS location, microphone or camera. Kahani never posts anything for you on Instagram, WhatsApp or anywhere else. When you share a story, the app hands a link, caption and poster or clip to the app you pick, and that app's own privacy policy applies.

---

## 4. Why we use your information

- **To run the app:** play videos, keep your guest or signed-in account, remember unlocks and Premium.
- **To sync your library** across phones when you sign in.
- **To handle Premium:** check purchases, renewals and cancellations.
- **To show ads** that keep Kahani free, and to confirm rewarded-ad unlocks.
- **To protect the service:** short-lived signed video links, rate limits, preventing ad-unlock fraud, and stopping piracy. Some Premium and app-only episodes show a small moving watermark with your random user ID, so leaked copies can be traced.
- **To improve Kahani:** daily usage totals and crash reports tell us which stories people finish and what breaks.
- **To help you** when you contact us.
- **To meet legal duties** and to protect our rights.

We do **not** sell your personal data, and we do not use it to make decisions about you that have legal or similarly significant effects.

---

## 5. Legal basis

### India (DPDP Act 2023)

We process your personal data:

- for **legitimate uses** allowed by section 7 of the DPDP Act: to provide the service you ask for when you choose to open the app and play stories (your guest ID, streaming, unlocks and the security checks that protect them), when you voluntarily give us information for a specific purpose (such as an e-mail asking for help), and to comply with the law; and
- on the basis of your **consent**, which you give by a clear action: continuing past the notice on the first screen, choosing to sign in, buying Premium, watching a rewarded ad, or answering the consent prompts the app shows. The first screen of the app shows the notice "By continuing, you confirm you are 18 or older and agree to our Terms and Privacy Policy. We collect app usage stats and crash reports to improve Kahani; turn this off in Profile.", with links to both.

**Usage statistics, crash reports and ads start only after you continue past that notice.** Before that, usage events wait only in the phone's memory and are not saved or sent. Usage statistics and crash reports are on by default; you can turn them off at any time in **Profile › Share usage data**, and nothing more is sent after that.

You can **withdraw your consent** at any time, as easily as you gave it:

- **Usage statistics and crash reports:** turn off **Profile › Share usage data**. It takes effect straight away.
- **Ads:** change your choices in Profile › Privacy settings (where shown), or in your phone's ad settings.
- **Everything else:** sign out or delete your account (Profile › Sign out / Delete account), or e-mail us (for example, to have your analytics record deleted).

Turning off Share usage data stops all new collection straight away, deletes unsent events on your phone and asks our server to delete your analytics record (first and last active day, install type, four funnel steps) at once. If your phone is offline at that moment, the record is deleted with your account or guest data, or within 30 days if you e-mail us. For other withdrawals, we stop the processing and delete the data unless the law requires us to keep it. Withdrawing consent does not affect processing done before it. If you withdraw consent, we may no longer be able to give you some features (for example, syncing your list).

### EU / UK users (GDPR)

- **Contract:** to provide the app, your account and Premium.
- **Consent:** for personalised ads and the ad-related data Google collects (through Google's consent form). You can withdraw it in Profile › Privacy settings.
- **Legitimate interests:** security and fraud prevention, aggregated analytics and crash reports to keep the app working well (you can turn these off in Profile › Share usage data), and non-personalised ads to keep the app free.
- **Legal obligation:** where the law requires us to keep or share information.

---

## 6. Who we share information with

We use the following service providers. Each one only gets what it needs to do its job, and we only use providers who are bound by their terms and privacy commitments to protect your data at least as well as this policy describes.

- **Supabase** (database, sign-in and server functions; it stores your account, library, unlocks, Premium status and analytics records). Our Supabase project is hosted in **Mumbai, India (ap-south-1)**. Privacy: https://supabase.com/privacy
- **Cloudflare** (video storage and delivery, and our share-link pages at https://kahani.tracksync.tech; sees IP addresses and requests to stream video, which include your random user ID in the signed link). Our share-link pages use no cookies and no analytics. Privacy: https://www.cloudflare.com/privacypolicy/
- **Google AdMob and Google User Messaging Platform** (ads and consent). Google receives the ad data in section 3d directly from your phone and uses it under its own privacy policy. Privacy: https://policies.google.com/privacy. How Google uses data from apps that use its services: https://policies.google.com/technologies/partner-sites
- **Google Sign-In** (optional sign-in). Privacy: https://policies.google.com/privacy
- **Sign in with Apple** (optional sign-in on iPhone). Privacy: https://www.apple.com/legal/privacy/
- **RevenueCat** (checks and manages subscriptions). Privacy: https://www.revenuecat.com/privacy
- **Apple App Store** (Premium subscriptions, iPhone only). Privacy: https://www.apple.com/legal/privacy/
- **Firebase Crashlytics** by Google (crash reports). Privacy: https://firebase.google.com/support/privacy

We may also share information if required by law, a court or a government authority, to protect the rights and safety of our users or ourselves, or with a buyer if Kahani is ever transferred (you would be told, and this policy would continue to apply).

### Data outside India

Our main database is in India (Mumbai). Some of our other providers (Cloudflare, Google, Apple and RevenueCat) run servers in several countries, so some data may be processed outside India (for example in the United States, the European Union or Singapore). We only use well-known providers with strong security, and we will follow any restrictions the Government of India places on transfers to particular countries.

---

## 7. How long we keep information

- **Account data** (name and e-mail, My List, likes, watch progress, ad unlocks, Premium status, sign-in sessions with their IP address and device information): until you delete your account. When you delete it in the app, it is deleted from our database straight away.
- **Guest records** (random ID, unlocks, Premium status, analytics record; no name, e-mail or phone): deleted automatically, with all their data, after **12 months without any use**. A daily clean-up does this. Guest records with Premium or a store subscription that is still active are kept.
- **Your analytics record** (first and last active day, install type, four funnel steps): until your account or guest record is deleted.
- **Daily usage totals:** totals per episode are deleted after about **120 days**, and all other totals after about **400 days**. These are counts (for example "1,240 people started episode 3 today") and do not identify anyone.
- **Raw usage events:** never stored on our server. On your phone they wait in a queue (at most 1,000 events) until sent, and are deleted if you turn off Share usage data. Our server ignores events more than 7 days old.
- **Rate-limit counters** (your user ID with what was requested, such as which episode was viewed, and the time window): deleted after about **2 days**, and straight away when an account is deleted.
- **Rewarded-ad confirmations** (Google's transaction ID, your user ID, the episode and the ad unit), kept so one ad cannot be used twice: deleted after **30 days**, and straight away when your account is deleted.
- **Video links:** streaming links expire after a short time. Download permissions last up to 7 days and are renewed when you are online.
- **Crash reports:** kept by Firebase Crashlytics for **90 days**.
- **Server and sign-in logs** kept by Supabase and Cloudflare (which can include IP addresses): kept for security for a limited period, typically **up to 90 days**, then deleted. These logs can outlast an account deletion by up to that period.
- **Purchase records:** Apple and RevenueCat keep their own records of purchases under their policies and for tax and accounting law.
- **Support e-mails:** until your question is resolved, then deleted within **12 months** unless we need them for a legal claim.
- **Backups:** deleted data may stay in our provider's routine backups for up to **7 days** before they are overwritten.

---

## 8. How we protect your information

- All connections between the app and our servers use encryption (HTTPS).
- Your sign-in session is stored in the app's private storage and is left out of phone and cloud backups.
- Database rules let each user read only their own rows. Only our server functions can change unlocks and Premium status.
- Videos are delivered through short-lived signed links. Downloads stay encrypted on your phone.
- Access to our admin tools is limited to us.

No system is 100% secure. If a personal data breach affects you, we will tell you and the authorities as the law requires.

---

## 9. Your rights and choices

### Rights under India's DPDP Act

- **Access:** ask for a summary of the personal data we hold about you, what we do with it, and who we have shared it with.
- **Correction and updating:** ask us to correct or complete inaccurate or incomplete data.
- **Erasure:** ask us to delete your data. You can also do this yourself in Profile › Delete account (signed in) or Profile › Delete my data (guest).
- **Grievance redressal:** complain to our Grievance Officer (section 12) and get a response.
- **Nominate:** name another person who can use these rights for you if you die or become unable to do so. E-mail us with their name and contact details.
- **Withdraw consent:** see section 5.

If you are not satisfied with our response to a grievance, you may complain to the **Data Protection Board of India**.

### Extra rights for EU / UK users

You can also ask us to restrict or stop certain processing, object to processing based on legitimate interests, and get a copy of your data in a portable format. You can complain to your local data protection authority.

### How to use your rights

E-mail **hello@tracksync.dev** from the e-mail address linked to your Kahani account. If you never signed in, include your **Support ID**, shown at the bottom of the Profile tab (tap it to copy it); e-mails sent from Profile › Help & feedback include it automatically. We may ask you to confirm it is you. We do not charge for this, and we reply within the times in section 12.

### Choices in the app and on your phone

- **Usage statistics and crash reports:** Profile › Share usage data (on or off).
- **Delete account or guest data:** Profile › Delete account (signed in) or Profile › Delete my data (guest).
- **Sign out:** Profile › Sign out (the app continues as a new guest; your account data stays with your account).
- **Ad consent** (EEA, UK, Switzerland): Profile › Privacy settings.
- **Ad personalisation on Android:** your phone's ad settings.
- **No ads at all:** Premium (iPhone app).

---

## 10. Age limit: 18 and over

**Kahani is only for adults aged 18 and over.** It is not meant for anyone under 18, and we do not knowingly collect personal data from anyone under 18. The first screen of the app asks every new user to confirm that they are 18 or older before continuing.

**Why the app store rating can be lower than 18+:** an app store age rating describes the **content**. Our videos include drama, romance, suspense and horror stories, mythological and devotional retellings, dramatised history, and short facts and motivation videos, with **no explicit sexual content**. Some horror stories are frightening, and the store ratings say so. The content itself may still be rated for teens. The rating does not change who Kahani is for: it is designed for, and offered to, adults.

If you are a parent or guardian and believe someone under 18 has used Kahani, e-mail **hello@tracksync.dev** and we will delete their data.

---

## 11. Deleting your account

**In the app, signed in:** go to **Profile › Delete account** and confirm. If you signed in with Apple, Apple asks you to confirm once more, and we also cancel Kahani's access to your Apple ID.

**In the app, as a guest:** go to **Profile › Delete my data** and confirm. This deletes your guest ID and everything stored with it on our server.

Deleting removes your account or guest ID and everything stored with it on our server **straight away**: your sign-in details, name and e-mail (if you signed in), My List, likes, watch progress, ad unlocks, rewarded-ad confirmations, Premium status and your analytics record. The app then continues as a new guest.

Please note:

- **Deleting your account does not cancel a Premium subscription.** Cancel it on your iPhone: Settings › your name › Subscriptions › Kahani.
- We also ask RevenueCat, our subscription provider, to delete its record for your user ID, unless a store subscription is still running (the store keeps billing it, and Restore purchases needs that record). In that case, e-mail us after the subscription has ended and we will delete it.
- The copy of your list, history and downloads **on your phone** stays until you uninstall the app or clear its data.

**Without the app:** see our account deletion page, https://kahani.tracksync.tech/delete-account, or e-mail **hello@tracksync.dev** with the subject "Delete my Kahani account" (guests: include your Support ID). We will delete it within 7 days.

---

## 12. Grievance Officer

In line with the Information Technology Act, 2000 and its rules, and the DPDP Act, 2023:

**Grievance Officer:** Jay Sohagiya
**E-mail:** hello@tracksync.dev
**Location:** Surat, Gujarat, India

We will acknowledge your complaint within **24 hours** and resolve it within **15 days**.

---

## 13. Changes to this policy

We may update this policy when the app or the law changes. We will change the effective date at the top and, for important changes, tell you in the app or by e-mail before they take effect.

---

## 14. Contact

Questions about this policy or your data: **hello@tracksync.dev**

Kahani is published on Google Play by Het Saraiya and on the Apple App Store by Jay Sohagiya, Surat, Gujarat, India.
