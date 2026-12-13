# Kahani · Google Play listing (v1, Android)

<!-- Google Play developer: Het Saraiya. Android v1 ships WITHOUT Premium:
     no Premium, subscriptions, "remove ads", exclusive series, prices or free
     trial anywhere on this page, in the screenshots or in the feature graphic.
     "Instagram" is a third-party trademark of Instagram, LLC / Meta Platforms.
     It appears only in the full description: once to say where Part 1 is
     posted, and in the non-affiliation line at the end. Never in the app name,
     short description, screenshot headlines, icon or feature graphic. -->

Language: English (en-US). Counts are Unicode code points (Python `len`), including spaces,
punctuation and line breaks. Copy each field from inside its code block.

## Store listing

### App name (28/30)

The dash is an en dash (U+2013).

```text
Kahani – Short Video Stories
```

### Short description (74/80)

```text
Short Hindi story series. Got a code from a reel? Watch the next part now.
```

### Full description (2301/4000)

Plain text, no emoji, no ALL CAPS, no ranking or price claims.

```text
Watched Part 1 of a story in a reel and want to know what happens next? Kahani is where the story continues. Enter the code shown in the reel, such as K482, or open a Kahani link, and the next part starts in the app. No waiting for the next post.

Short series, told in parts
Kahani is a home for short vertical video series. Each part is about 1 to 2 minutes, so you can watch one on a short break or keep going part after part. Explore mythology, history and devotional stories, follow a romance, try a suspense or horror series, or pick up a surprising fact or a little motivation.
The stories are told in Hindi. The app's menus and buttons are in English.

Free to watch, supported by ads
Kahani is free to watch. Some parts play right away. When a part is locked, watch one short ad and it unlocks the next 3 parts of that series. Ads also appear as a short break between parts (never in the middle of a part), as a banner on Home and between clips in Shorts.

From the reel to the next part
• Part 1 of each story is posted on our Instagram pages. Type the code from the reel in Search to jump straight to the next part.
• Open a Kahani link to go to that part in the app. If you install Kahani from the link, that part opens on first launch.
• A row on Home collects the latest follow-up parts in one place.

Made for watching
• Swipe up for the next part, tap to pause, hold for 2x speed.
• Continue watching from where you stopped.
• Shorts: quick clips, each with a button to watch the full story from Part 1.
• Can't decide? Tap Surprise me and spin the Story wheel.
• My List for the series you follow, plus your watch history.
• Download unlocked parts to watch without internet (up to 5 at a time).
• Share a part with friends as a poster or a 15-second clip with a link.
• Keep a daily watch streak going.
• Light and dark mode.

Your account
Sign-in is optional. Sign in with Google to keep My List and your progress with your account. You can delete your account, or your data as a guest, at any time from Profile.

For adults
Kahani is intended for viewers aged 18 and over.

Questions or feedback? Write to us at hello@tracksync.dev.

Kahani is an independent app. It is not affiliated with, endorsed by or sponsored by Instagram or Meta. Instagram is a trademark of Instagram, LLC.
```

## Release notes (What's new), v1.0.0

### Release notes (361/500)

Paste into Release › Release notes, inside `<en-US>` … `</en-US>`.

```text
Welcome to the first release of Kahani.
• Enter a reel code like K482 or open a Kahani link to go straight to the next part.
• Free to watch: one short ad unlocks the next 3 parts of a series.
• Shorts, the Story wheel, My List, history and offline downloads.
• Daily watch streak, light and dark mode.
Thanks for watching. Send feedback to hello@tracksync.dev.
```

## Store settings and app content

| Field | Value |
|---|---|
| App or game | App |
| Category | Entertainment |
| Tags (pick up to 5 from Play Console's list) | Video streaming / Short-form video, Entertainment, Drama, Mythology, Horror (use the closest tags the Console offers; do not type keywords) |
| Contact email | hello@tracksync.dev |
| Website | **https://kahani.tracksync.tech** (required: AdMob reads `app-ads.txt` from the website in this field) |
| Privacy policy URL | https://kahani.tracksync.tech/privacy (same value as the `PRIVACY_URL` build setting) |
| Delete account URL (Data safety) | https://kahani.tracksync.tech/delete-account |
| Contains ads | Yes (AdMob: rewarded, interstitial, banner, native) |
| In-app purchases | No (v1 ships without Premium; `REVENUECAT_ANDROID_KEY` stays empty) |
| Target audience | 18 and over only |
| Content rating | Answers in `docs/store/forms.md` section 1.5 (horror counts as frightening; no gambling, no user chat) |
| Countries | India only for v1 (see `docs/store/forms.md`, "Countries and availability") |
| Developer name | Het Saraiya |

Checks before saving:
- No "Premium", "subscription", "ad-free", "remove ads", "exclusive", price or trial wording on this page.
- No "best", "#1", "top", "free download" or similar claims; no emoji; no ALL CAPS words.
- "Instagram" only in the full description (where Part 1 is posted, and the non-affiliation line). Never in the app name or short description.
- The description says the stories are in Hindi and the menus are in English. Never claim "Hindi and English" stories.

## Screenshots and feature graphic

**On hold until real series are live in the catalog.** Don't make or upload screenshots before then, and
**never upload anything from `design-proposals/store-assets/`**: those drafts show an old Hindi screen design,
an early-access screen, Premium (android-4) and 5–9 minute parts. None of that is in the app.

When the time comes:

1. Capture from the **Android release-config build** (`config/prod.json`) against the **live catalog**. Release
   builds block screen capture (FLAG_SECURE), so use a capture-only build that turns that off. Never upload that
   build to Play.
2. At least 2, ideally 6–8, phone screenshots, 1080 × 1920 or larger (9:16), PNG or JPEG.
3. Every frame must match what Android v1 really does:
   - **English app screens only.** Hindi series titles and posters are fine, because they are the real content.
   - **No Premium anywhere:** no Premium screen, gold Premium badges, Exclusive series, "ad-free", prices or trials.
   - **No early access:** nothing like "tomorrow's story today" or an "early" (जल्दी) badge. New parts come out for everyone at the same time.
   - Part lengths shown are **1–2 minutes**, like the real episodes.
   - **No Instagram logo, glyph or gradient** in any frame. Pick frames where none shows, or crop it out.
4. Headlines are short, in English, and **never contain "Instagram"** or claim "Hindi and English". Suggested set:
   - Home: "Part 1 ended on a cliffhanger? Watch the next part now"
   - Search with a code: "Type the code from the reel, jump to the next part"
   - Series page: "Short Hindi series in 1–2 minute parts"
   - Unlock sheet: "Watch one ad, unlock the next 3 parts"
   - Player: "Swipe up for the next part"
   - Downloads or Story wheel: "Download parts and watch offline" / "Can't decide? Spin the Story wheel"
5. **Feature graphic** (`docs/store/play_feature_graphic.png`, 1024 × 500): rebuild it from posters of series that
   are live in the catalog (the current one uses demo posters the release app never shows). No Instagram logo,
   no Premium. If it uses AI-made art, keep a note of the generator and its terms.
