# Kahani · App Store listing (v1, iPhone)

<!-- Apple seller: Jay Sohagiya. iPhone v1 ships WITH Premium
     (REVENUECAT_IOS_KEY is set). "Instagram" is a third-party trademark of
     Instagram, LLC / Meta Platforms. It appears only in the description: once
     to say where Part 1 is posted, and in the non-affiliation line. Never in
     the name, subtitle, promotional text, keywords or screenshot headlines.
     Do not mention Android or Google Play anywhere in this listing. -->

Language: English (U.S.). Counts are Unicode code points (Python `len`), including spaces,
punctuation and line breaks. Copy each field from inside its code block.

## App information

### App name (28/30)

The dash is an en dash (U+2013).

```text
Kahani – Short Video Stories
```

### Subtitle (27/30)

```text
Short series, next part now
```

| Field | Value |
|---|---|
| Primary category | Entertainment |
| Secondary category | optional (none needed) |
| Age rating | answers in `docs/store/forms.md` section 2.2, then the 18+ override |
| Copyright | see below |
| Support URL (required) | https://kahani.tracksync.tech/support (shows the support address `hello@tracksync.dev`; Apple needs a web page, not an e-mail address) |
| Marketing URL | **https://kahani.tracksync.tech** (fill it in: AdMob reads `app-ads.txt` from this site) |
| Privacy Policy URL (required) | https://kahani.tracksync.tech/privacy (same page as the `PRIVACY_URL` build setting) |
| Terms of Use (EULA) | https://kahani.tracksync.tech/terms (also linked at the end of the description) |

Terms of Use / EULA (Guideline 3.1.2): the description must contain a working Terms of Use link,
or the custom EULA field must be filled. The description below already ends with the Terms and Privacy links.
The subscription group, both products (monthly, yearly) and their display names, durations and prices are set
under In-App Purchases › Subscriptions; the app also shows the terms, privacy links and the renewal notice on the
Premium screen.

### Copyright (17 characters)

Type it **without** the © sign. App Store Connect adds © itself, so typing it gives "© © 2026 Jay Sohagiya".

```text
2026 Jay Sohagiya
```

## Version information (1.0)

### Promotional text (135/170)

Can be changed at any time without a new build.

```text
Got a code from a reel? Enter it and watch the next parts now. Short Hindi story series, free with ads, or ad-free with Kahani Premium.
```

### Description (3295/4000)

```text
Watched Part 1 of a story in a reel and want to know what happens next? Kahani is where the story continues. Enter the code shown in the reel, such as K482, or open a Kahani link, and the next part starts in the app. No waiting for the next post.

SHORT SERIES, TOLD IN PARTS
Kahani is a home for short vertical video series. Each part is about 1 to 2 minutes, so you can watch one on a short break or keep going part after part. Explore mythology, history and devotional stories, follow a romance, try a suspense or horror series, or pick up a surprising fact or a little motivation.
The stories are told in Hindi. The app's menus and buttons are in English.

FREE TO WATCH WITH ADS
Kahani is free to watch. Some parts play right away. When a part is locked, watch one short ad and it unlocks the next 3 parts of that series. Ads also appear as a short break between parts (never in the middle of a part), as a banner on Home and between clips in Shorts.

FROM THE REEL TO THE NEXT PART
• Part 1 of each story is posted on our Instagram pages. Type the code from the reel in Search to jump straight to the next part.
• Open a Kahani link to go to that part in the app.
• A row on Home collects the latest follow-up parts in one place.

MADE FOR WATCHING
• Swipe up for the next part, tap to pause, hold for 2x speed.
• Continue watching from where you stopped.
• Shorts: quick clips, each with a button to watch the full story from Part 1.
• Can't decide? Tap Surprise me and spin the Story wheel.
• My List for the series you follow, plus your watch history.
• Download unlocked parts to watch without internet.
• Share a part with friends as a poster or a 15-second clip with a link.
• Keep a daily watch streak going.
• Light and dark mode.

KAHANI PREMIUM (OPTIONAL)
• Every released part unlocked, with no ads to watch first.
• No ads anywhere in the app.
• Exclusive series available only to Premium members.
• Unlimited downloads (free viewers keep up to 5 at a time).
Premium does not give early access: new parts come out at the same time for everyone.

Premium is an auto-renewing subscription, available monthly or yearly. Prices are shown in the app before you buy and may vary by country. If you are eligible, a free trial may be offered; its length is shown before you subscribe.

Payment will be charged to your Apple ID account at confirmation of purchase. The subscription automatically renews unless it is cancelled at least 24 hours before the end of the current period. Your account will be charged for renewal within 24 hours before the end of the current period. You can manage and cancel your subscription in your App Store Account Settings at any time after purchase. Any unused portion of a free trial is forfeited when you purchase a subscription.

YOUR ACCOUNT
Sign-in is optional. Sign in with Apple or Google to keep My List, your progress and Premium with your account. You can delete your account, or your data as a guest, at any time from Profile.

FOR ADULTS
Kahani is intended for viewers aged 18 and over.

Kahani is an independent app. It is not affiliated with, endorsed by or sponsored by Instagram or Meta. Instagram is a trademark of Instagram, LLC.

Terms of Use: https://kahani.tracksync.tech/terms
Privacy Policy: https://kahani.tracksync.tech/privacy
```

A Kahani link opens a page with an "Open in the Kahani app" button (or, once Universal Links ship, the app
directly), so the sentence is true either way.

### Keywords (99/100)

Comma-separated, no spaces. None of these repeat a word from the name (Kahani, Short, Video, Stories) or the
subtitle (series, next, part, now), and "instagram" is never a keyword.

```text
episodes,mythology,suspense,thriller,romance,horror,history,facts,motivation,devotional,hindi,drama
```

### What's New (391/4000)

App Store Connect does not show What's New for the first version (1.0). Keep this text for the first update, or shorten it then.

```text
Welcome to the first release of Kahani.
• Enter a reel code like K482 or open a Kahani link to go straight to the next part.
• Free to watch: one short ad unlocks the next 3 parts of a series.
• Kahani Premium: no ads, every released part, exclusive series and unlimited downloads.
• Shorts, the Story wheel, My List, history and offline downloads.
• Daily watch streak, light and dark mode.
```

## Screenshots

**On hold until real series are live in the catalog.** Don't make or upload screenshots before then, and
**never upload anything from `design-proposals/store-assets/`**: those drafts show an old Hindi screen design,
an early-access screen and 5–9 minute parts. None of that is in the app.

When the time comes:

1. Capture from the **iPhone release-config build** (`config/prod.json`) against the **live catalog**. The app
   blurs video and shows a moving watermark during screen capture, so use the Simulator or a capture-only build
   with that turned off. Never submit that build.
2. 6.9" set at 1320 × 2868 (or 6.5" at 1242 × 2688), opaque PNG, 3 to 10 images.
3. Every frame must match what the iPhone app really does:
   - **English app screens only.** Hindi series titles and posters are fine, because they are the real content.
   - **No early access:** nothing like "tomorrow's story today" or an "early" (जल्दी) badge.
   - Part lengths shown are **1–2 minutes**, like the real episodes.
   - **No Instagram logo, glyph or gradient** in any frame. Pick frames where none shows, or crop it out.
   - Premium may appear (iPhone sells it), but only as the real Premium screen.
4. Headlines are short, in English, and **never contain "Instagram"** or claim "Hindi and English". Suggested set:
   - Home: "Part 1 ended on a cliffhanger? Watch the next part now"
   - Search with a code: "Type the code from the reel, jump to the next part"
   - Series page: "Short Hindi series in 1–2 minute parts"
   - Unlock sheet: "Watch one ad, unlock the next 3 parts"
   - Player: "Swipe up for the next part"
   - Premium screen: "Go Premium: no ads, every part, exclusive series"
