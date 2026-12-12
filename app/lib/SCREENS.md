# Screen contracts (for screen agents)

Foundation owns everything outside `lib/screens/**`. Screen agents replace
the **stub** files listed below, keep the **exact class name + constructor**,
and only use the APIs documented here. If something is missing, implement it
privately inside your screen file and mention it in your report.

Design: `$DESIGN/<Name>.dc.html` (exact CSS/copy) and `$SHOTS/<Name>.png`
(DESIGN = `scratchpad/design`, SHOTS = `scratchpad/shots`). Light theme in the
design; dark theme comes free from tokens. Read the spec `BUILD_SPEC.md` rules.

## 0. Ground rules

- **Imports.** Flutter Material is the `material_ui` package here:
  `import 'package:material_ui/material_ui.dart';` (NOT `package:flutter/material.dart`).
  Also `package:flutter/services.dart`, `package:provider/provider.dart`.
- **Constructors stay `const`** (the shell builds `const HomeScreen()` etc.).
- **Strings:** every visible string via `final s = S.of(context);`
  (`lib/l10n/strings.dart`). Content text via the model: `ep.titleFor(s.lang)`,
  `series.descriptionFor(s.lang)`, `genre.titleFor(s.lang)` / `genre.labelFor(s.lang)`
  (upper-case English word for badges). Need a string that is not there? Add a
  private `_t(s, 'en', 'hi')` helper in your file and report it.
- **Design system:** `import '../../design/widgets/widgets.dart';` (exports
  tokens, motion and all shared widgets). Colours: `final c = context.colors;`
  Text: `KText.display/title/heading/body/bodyStrong/caption/label` +
  `.copyWith(color: c.ink)`. Spacing `KSpace.s1..s8`, `KSpace.gutter` (16),
  radius `KRadius.sm/md/lg/full`, sizes `KSize.*`.
- **Content-neutral:** chrome only bg/surface/ink; saffron `c.primary` only for
  play / progress / active / links; gold `c.gold` only for Premium; genre as a
  word, never a colour; players/shorts/ads/end screens pure `Colors.black`
  (use `KahaniColors.video` there for saffron etc.).
- **Motion:** use `Pressable` for every tap target (scale .94 + haptic), `KMotion.*`
  durations/curves, `showKSheet` for sheets, `Shimmer`+`Skeleton` for loading
  (never spinners), `KImage`/`Thumb` (200 ms fade-in). If `context.reduceMotion`
  → fades only. Hero tags: `HeroTags.episode(id)`, `HeroTags.series(id)`.
- **Layout:** no overflow at textScale 1.6 (the app's cap) and with Hindi: `Flexible`/`Expanded`
  + `maxLines` + `TextOverflow.ellipsis`. Respect safe areas. Tablets/foldables:
  wrap page content in `KContentWidth` (600 dp, centred); sheets cap at 640 dp.
- **Perf:** `const` widgets, `context.select` for narrow rebuilds (UserPrefs
  notifies every 5 s while a video plays), `RepaintBoundary` around video, dispose
  controllers / ads you create. Never create `VideoPlayerController` directly
  — use `VideoPool`.
- **Navigation:** only through `AppNav` (`lib/app/routes.dart`). Popping your own
  route with `Navigator.of(context).pop(result)` is fine.
- `flutter analyze` must be clean for your files.

## 1. Providers (all from `main.dart`)

| Type | Get it | What for |
|---|---|---|
| `UserPrefs` (ChangeNotifier) | `context.watch/select/read<UserPrefs>()` | language, interests, autoplay, reminder, themeMode, myList, likes, progress, history, streak |
| `Catalog` (ChangeNotifier) | `context.watch<Catalog>()` | all content + queries |
| `AccessController` (ChangeNotifier) | `context.watch<AccessController>()` | locks: `gate(ep)` |
| `PremiumService` (ChangeNotifier) | `context.watch<PremiumService>()` | isPremium, plans, buy, restore |
| `AdService` (ChangeNotifier) | `context.read<AdService>()` | rewarded, interstitial, native ads |
| `DownloadService` (ChangeNotifier) | `context.watch<DownloadService>()` | offline downloads |
| `AuthService` (ChangeNotifier) | `context.watch<AuthService>()` | Google / Apple sign-in (phone OTP behind `PHONE_LOGIN`) |
| `ShellController` (ChangeNotifier) | `context.watch<ShellController>()` | current tab, reselect |
| `ShareService` (plain) | `context.read<ShareService>()` | share to WhatsApp/Instagram/copy |
| `VideoPool` (plain) | `context.read<VideoPool>()` | video controllers (≤3 alive, 2 on low-RAM Android) |
| `DeepLinkController` | (foundation only) | |

### Models (`lib/models/models.dart`)
- `Genre { id, title, titleEn, art, sortOrder; titleFor(lang); labelFor(lang) }`
- `Series { id, genre, title, titleEn, description, descriptionEn, poster, trailerUrl, totalEpisodes, appOnly, exclusive (Premium-only series), newEpDaily, views, tags; titleFor, descriptionFor, hasTrailer }`
- `Episode { id, seriesId, episodeNumber, title/titleEn, summary/summaryEn, cliffhanger/cliffhangerEn, appCode ('K482' or ''), partLabel/partLabelEn ('भाग 2'/'Part 2'), access (EpisodeAccess.free|ad|premium), likes, videoUrl, clipUrl, durationSec, poster, aspectRatio, tags, publishAt, featured, todaysPickDate ('YYYY-MM-DD' IST or ''), instagramPart2; duration, isHls, fromInstagram (instagramPart2 OR code+part label), hasCode; titleFor, summaryFor, cliffhangerFor, partLabelFor }`
- `Short { id, seriesId, episodeId, title/titleEn, caption/captionEn, videoUrl, poster, likes, durationSec; titleFor, captionFor }`
- Images (`poster`, `art`) are `asset:assets/art/x.webp` or https: render with `KImage(src)` / `Thumb(image: src)`, or `KImage.provider(src)`.
  Network images are kept on disk (`CachedNetImage`) and decoded at a bounded width (`cacheWidth`, else screen width, rounded to shared steps by `KImage.decodeWidth`); pass `cacheWidth` for small tiles.
- Demo `durationSec` values are design values; the demo videos are short samples. In the player prefer `controller.value.duration` once initialised.

### Catalog (`lib/state/catalog.dart`)
`isReady`, `loading`, `offline`, `error`, `version` (bumps only when content changes: `context.select<Catalog, int>((c) => c.version)` instead of `watch`), `refresh()`, `whenReady()`;
`genres`, `series`, `episodes`, `shorts`;
`genreById(id)`, `seriesById(id)`, `episodeById(id)`, `shortById(id)`, `byCode('K482')` (forgiving: 'k 482', '482'),
`seriesOf(ep)`, `genreOfSeries(series)`, `episodesOf(seriesId)` (ordered), `episodeCount(series)` (planned total e.g. 40),
`firstEpisode(seriesId)`, `nextAfter(ep)`, `previousBefore(ep)`,
`byGenre(genreId)`, `forYou(interests)`, `todaysPick(interests)` (admin's `todays_pick_date` for today's IST date first), `fromInstagram` (Part 2s with codes),
`latest`, `continueWatching(prefs)`, `resumeEpisode(seriesId, prefs)`,
`search(query) → SearchResult { Episode? codeMatch; List<Series> series; List<Episode> episodes; isEmpty }`.

### UserPrefs (`lib/state/user_prefs.dart`)
Read: `onboardingDone`, `language` (always 'en'), `isHindi` (always false), `interests`, `autoplay`, `reminder`, `themeMode`,
`myList` (series ids), `inMyList(id)`, `isLiked(id)`, `positionOf(epId)`, `isCompleted(epId)`,
`progressFraction(epId, durationSec)`, `inProgressIds`, `lastPlayedId`, `history` (`HistoryEntry{episodeId, at}` newest first),
`streak` → `Streak{current, best, week (Mon..Sun bools), todayIndex}`.
Write: `setInterests([...])`, `setAutoplay(b)`, `setReminder(b)`, `setThemeMode(ThemeMode.dark)`,
`toggleMyList(seriesId) → Future<bool added>`, `toggleLike(id) → Future<bool>`, `like(id)` (double-tap, add only),
`saveProgress(epId, position)` (call ~1/s while playing; throttled to disk; listeners hear it only on a new episode/day or every 5 s), `markCompleted(epId)`, `clearHistory()`.
`hasHistory` (cheap for selectors). Lists from Catalog and UserPrefs are cached and read-only.
Streak days are recorded automatically (≥30 s watched or completed).

### Access (`lib/state/access.dart`)
`gate(ep) → Gate.open | adOrPremium | premiumOnly | hidden`, `canPlay(ep)`, `isLocked(ep)` (episodes not out yet are `hidden` for everyone, Premium included),
`adBatch(ep)` (parts one rewarded ad unlocks: `ep` + the next `ad` parts of its series, `AppConfig.adUnlockEpisodes` in total),
`unlockWithAd(epId) → Future<List<String> ids>` (unlocks that batch), `isPremium`, `premiumAvailable`,
`isExclusive(ep)` (its series is `exclusive`: every part `premiumOnly`, ad unlocks ignored; `hidden` when Premium is switched off, since the server never opens them without Premium).
Episode list labels: open+free (not exclusive) → `s.free`; `adOrPremium` → `s.premiumOrAd`; `premiumOnly` → `s.premiumOnlyLabel`.

### PremiumService (`lib/services/premium_service.dart`)
`isPremium`, `available` (false → hide Premium UI), `isDemo` (show `s.demoPremiumNote`), `busy`,
`plans` (yearly first) / `plan(PlanPeriod.yearly)` → `PremiumPlan{period, price?, monthlyEquivalent?, savePercent?, trialDays, isYearly}`
(price null → `s.pricePlaceholder`), `buy(plan) → PurchaseOutcome.success|cancelled|failed|unavailable`, `restore() → Future<bool>`, `lastError`.

### AdService (`lib/services/ad_service.dart`)
`ready`, `enabled` (false for Premium), `rewardedReady`, `interstitialReady`,
`showRewarded() → Future<bool earned>` (debug builds without ads return true after 0.6 s so flows can be tested),
`onEpisodeCompleted()`, `breakDue`, `showInterstitial() → Future<bool shown>`,
`createNativeAd(templateType: TemplateType.medium|small, onLoaded: (ad){}, onFailed: (){}, dark: true) → NativeAd?`
(render `SizedBox(height: 320 /* medium */ or 90 /* small */, child: AdWidget(ad: ad))` after `onLoaded`; `ad.dispose()` in dispose).
`AdWidget`, `NativeAd`, `TemplateType` are re-exported by ad_service.dart.

### DownloadService
`isDownloaded(id)`, `isDownloading(id)`, `progressOf(id)` (0..1 or null), `downloadedIds`, `totalBytes`, `bytesOf(id)`,
`freeSlotsLeft`, `canDownloadMore`, `canDownload(ep)` (mp4 only), `download(ep) → DownloadResult.done|limitReached|notSupported|locked|failed` (`locked`: server refused the offline token → `s.downloadLocked`), `remove(id)`.
Messages: `s.downloadLimit(AppConfig.freeDownloadLimit)`, `s.downloadFailed`, `s.downloadNotSupported`, `s.downloadStarted`.

### AuthService
`isDemo` (show `s.demoCodeHint(AppConfig.demoOtpCode)` / `s.demoSignInNote`), `isSignedIn` (Google, Apple or phone; on a backend build only with a real non-anonymous session), `provider` (`SocialProvider.google|apple`, null for phone), `email` (null for Apple's hidden relay → `s.signedInWith('Apple')`), `phone`, `maskedPhone` ("+91 98••• ••210"), `displayName` (null → e-mail name, else `s.yourAccount` when signed in, `s.guest` otherwise),
`googleAvailable`, `appleAvailable` (both true in a debug demo; false in a release build without a backend, which never simulates sign-in),
`signInWith(SocialProvider.google|apple)` / `signInWithGoogle()` / `signInWithApple()` → `SocialSignInResult.ok|cancelled|unavailable|failed` (`s.signInUnavailable` / `s.signInFailed`; cancelled = no message). Demo: simulated "Demo viewer". Backend: native sheet → `POST /auth/v1/token?grant_type=id_token` linking the anonymous user (`link_identity`), or, only for `identity_already_exists` / `email_exists`, signing in to the existing account (then the `merge-guest` function moves the guest's ad unlocks / Premium; any other refusal = failed).
`deleteAccount() → DeleteAccountResult.deleted|cancelled|failed` (Profile › Delete account: `delete-account` function, Apple users confirm in Apple's sheet so their tokens are revoked; then a fresh guest).
`codeLength` (4 demo / 6 Supabase), `AuthService.normalizeIndianPhone(raw)`,
`sendOtp(raw) → OtpSendResult.sent|invalidPhone|failed`, `verifyOtp(raw, code) → OtpVerifyResult.ok|wrongCode|failed`,
`signOut()` (back to a fresh anonymous user; also forgets the Google account). Phone OTP is shown only when `AppConfig.phoneLogin` (`--dart-define=PHONE_LOGIN=true`).

### ShareService
`ShareService.linkFor(ep) → Uri` (https://kahani.app/k482), `ShareService.displayLink(uri)` ("kahani.app/k482"),
`ShareService.captionFor(s, ep)` (cliffhanger + "Watch Part 2 free on Kahani: link"),
`share(target: ShareTarget.whatsappStatus|instagramStory|whatsappChat|copyLink|system, caption:, link:, episode:, media: ShareMedia.clip|poster|none) → ShareOutcome.shared|copied|dismissed|failed`.

### InstallHandoff (`lib/services/install_handoff.dart`)
First open after installing from a share link (backend/cloudflare-links): `handoff.run(newViewer: !prefs.onboardingDone)` → `kahani://` link or null, once per install.
Android: Play Install Referrer (`kahani_code=K482` / `kahani_ep=<id>`, channel `kahani/install`, `InstallReferrer.kt`); iOS: clipboard marker `kahani:K482` / `kahani:e/<id>` (read only if `Clipboard.hasStrings()`, cleared after).
main.dart hands the link to `DeepLinkController.handle`; `links.waitFor(...)` makes `AppNav.afterSplash` wait for it (max 5 s). Pure parsers: `linkFromInstallReferrer`, `linkFromClipboard`.

### Analytics (`lib/services/analytics.dart`) and CrashReporting (`lib/services/crash_reporting.dart`)
One-liners anywhere: `Analytics.I.episodeStart(ep)`, `.episodeComplete(ep)`, `.adUnlock()`, `.interstitialShown()`, `.paywallView()`,
`.premiumPurchase('yearly')`, `.share(target.name)`, `.searchCodeUsed()`, `.fromInstaOpen('link'|'code')`. Queued in SharedPreferences,
sent to the `track` function every 60 s / on pause / at 50 events; off without a backend and in tests (`Analytics.I` is a no-op until main.dart installs it).
`CrashReporting.init()` (after runApp): Crashlytics only when google-services.json / GoogleService-Info.plist are in the build.

### VideoPool (`lib/services/video_pool.dart`)
`await pool.episode(ep, startAt: prefs.positionOf(ep.id))` → initialised controller (uses the offline file if downloaded);
`pool.short(short)` (looping); `pool.prefetchEpisode(next)` / `prefetchShort` (token only, right away);
`pool.preloadEpisode(next)` / `preloadShort(s)` (video, only once the current one plays well); `pool.keepOnly({ids...})`
(keys: episode id, or `VideoPool.shortKey(short.id)`); `pool.peek(key)`, `pool.whenReady(key)`, `pool.pin(key)` (on screen:
never evicted), `pool.release(key)`, `pool.pauseAll()`. Max 3 alive (LRU), 2 when `pool.lowMemory`. A release before
ready throws `VideoReleased` (ask again if still on screen; never show it). Init times out after 45 s (one more 45 s while it is still downloading).
Do NOT dispose pool controllers yourself; call `keepOnly`/`release` in dispose.
Wrap video in `RepaintBoundary`; screen awake only while playing: `PlaybackWakelock.set(this, playing)` (`player/video_chrome.dart`).

### Helpers
`formatDuration(Duration)` → "1:48" (`lib/state/rules.dart`), `s.compactCount(n)` → "2.1L"/"12K", `s.fileSize(bytes)`,
`s.timeLeft(duration)`, `s.watchedAgo(at, now)`, `normalizeAppCode(text)`, `isShortsAdSlot(index, every)`,
`shortsClipIndex(index, every)`, `AppConfig.*` (`lib/config.dart`: `shortsNativeAdEvery`, `freeDownloadLimit`, `supportEmail`, `termsUrl`, `privacyUrl`).
`routeObserver` (routes.dart) + `RouteAware` to pause video when covered.

## 2. AppNav (`lib/app/routes.dart`)

```dart
AppNav.afterSplash(context)                // Splash → (deep link → Home+FromInsta) | Interests | Home
AppNav.afterInterests(context)             // → Login (onboarding); also "Skip"
AppNav.finishOnboarding(context)           // Login done / "Later" → Home (clears stack)
AppNav.openLogin(context) → Future<bool>   // from Profile
AppNav.switchTab(context, AppTab.shorts)   // AppTab.home|shorts|myList|profile (lib/app/shell.dart)
AppNav.openSeries(context, seriesId)
AppNav.openSearch(context, {query, genreId})
AppNav.openPlayer(context, episodeId, {replace = false})   // shows Unlock sheet first if locked
AppNav.openShortsFullStory(context, seriesId)              // series page + player at ep 1
AppNav.openFromInsta(context, episodeId)
AppNav.openByCode(context, 'K482') → bool
AppNav.openPremium(context) → Future<bool isPremiumNow>
AppNav.showUnlockSheet(context, episodeId) → Future<bool playable>
AppNav.openAdBreak(context, nextEpisodeId) → Future<void>  // only when ads.breakDue
AppNav.showShareSheet(context, episodeId)
AppNav.toast(context, message)
```

## 3. Screens

Stub files contain `// STUB created by the foundation`. Replace all of it.

### A. Onboarding — `Splash`, `Interests`, `Login`

> **English only (Dec 2026):** the Language screen, the player's EN·हिं toggle and the Profile language row were removed. `UserPrefs.language` is always `'en'`. Hindi copy stays in `strings.dart` so it can be turned back on.
- `lib/screens/onboarding/splash_screen.dart` — `class SplashScreen extends StatefulWidget { const SplashScreen({super.key}); }`
  Design `Splash`. Logo `KahaniLogo(height: …)`, `s.appName`, `s.tagline` (no Hindi name). After `KMotion.splash` (1.3 s, first open) or ~0.9 s (returning viewers) call `AppNav.afterSplash(context)` exactly once.
- `lib/screens/onboarding/interests_screen.dart` — `const InterestsScreen({super.key})`. Design `Interests`.
  First setup step: `s.skip`, `s.stepOf(1,2)`, `s.interestsTitle`, `s.interestsSub`, 3-column grid of `catalog.genres` (art via `KImage(g.art)`, English name `g.titleFor('en')` only; fallback names `s.genreName(id)` if catalog empty), selected = saffron outline + scale .95.
  CTA `s.continueSelected(n)` (disabled until enough picks; show `s.pickMore(n)`). Save `prefs.setInterests(ids)` then `AppNav.afterInterests` (→ Login, step 2 of 2). Skip → `AppNav.finishOnboarding` (straight to Home; sign-in stays in Profile).
- `lib/screens/onboarding/login_screen.dart` — `const LoginScreen({super.key, this.onboarding = false})`. Design `Login`.
  Default (`AppConfig.phoneLogin` false): back, `s.later`, `s.stepOf(2,2)` (only when onboarding), `s.loginTitle`, `s.socialLoginSub`, three benefit rows (`s.loginBenefitList/Premium/Private`), then `SignInButton` (`design/widgets/sign_in_buttons.dart`): **Apple first, iPhone only** (`s.continueWithApple`; App Store 4.8), then Google (`s.continueWithGoogle`; `LoginScreen.showGoogle(auth)`: hidden in release builds when not set up, shown in debug so the tap explains), same size, labels wrap to 2 lines at large text; busy = the tapped button dims, all disabled; error note under the buttons; demo note `s.demoSignInNote`; terms footer.
  `PHONE_LOGIN=true`: `s.loginSub`, `s.mobileNumber`, `s.countryCode`, hint `s.phoneHint`, `s.otpNote(auth.codeLength)`, `s.sendCode`, `s.or`, the same provider buttons, `s.termsPrefix/terms/and/privacyPolicy/termsSuffix` (links → url_launcher `AppConfig.termsUrl/privacyUrl`). Tests can force it with `LoginScreen.debugPhoneLogin`.
  OTP step: `s.enterCode`, `s.codeSentTo(phone)`, `s.verify`, `s.resendCode`/`s.resendIn(sec)`, `s.changeNumber`, errors `s.invalidPhone`, `s.wrongCode`, `s.somethingWrong`; demo hint.
  Success/Later: onboarding ? `AppNav.finishOnboarding(context)` : `Navigator.pop(context, signedIn)`.

### B. Home + Search + FromInsta
- `lib/screens/home/home_screen.dart` — `const HomeScreen({super.key})` (tab body; no bottom bar — the shell draws it). Design `Home`.
  Header: `KahaniLogo` + `s.appName`; `StreakBadge(label: s.streakDays(prefs.streak.current))` (→ Profile tab); `PremiumPill(label: s.premium)` → `AppNav.openPremium` (hide if `premium.isPremium` or `!premium.available`).
  Search field (tap → `AppNav.openSearch`) `s.searchHint` + `KBadge('K482', tone: KBadgeTone.light)`.
  Genre chips: `KChip(label: s.forYou, selected:)` + one per `catalog.genres` (filter Home in place, or `AppNav.openSearch(genreId:)`).
  Hero: `catalog.todaysPick(prefs.interests)` — `Thumb(height: 210, topLeft: KBadge(s.todaysPick, tone: primary), duration at top, title KText.title white, subtitle s.dotJoin([series.titleFor, s.epShort(n), if appOnly s.appOnly]), trailing round saffron play)` → `AppNav.openPlayer`.
  Rows: `SectionHeader(title: s.fromInstagramRow, actionLabel: s.seeAll)` with `catalog.fromInstagram` (112x196, `KBadge(ep.partLabelFor(lang).toUpperCase() …, tone: primary)`, `s.codeLabel(ep.appCode)`) → `AppNav.openFromInsta`;
  `s.continueWatching` (`catalog.continueWatching(prefs)`, 200x112, `s.timeLeft`, progress) → `openPlayer`; then genre rows (`s.popularIn(genre)`, `catalog.forYou(interests)`; exclusive series: `topLeft: ExclusiveBadge(s.premiumBadge)`) → `openSeries`; `s.newEpisodes` (`catalog.latest`).
  Loading: Shimmer skeletons while `!catalog.isReady`; `catalog.offline` → `s.offlineBanner` + `s.retry`. Pull-to-refresh `catalog.refresh()`. Reselect tab (`shell.reselectCount`) → scroll to top.
- `lib/screens/search/search_screen.dart` — `const SearchScreen({super.key, this.initialQuery, this.genreId})`. Design `Explore`.
  Back, autofocus field `s.searchFieldHint`, debounce 150 ms, `catalog.search(q)`; code match card `s.appCodeMatch` (+ `KButton(label: s.play)` → `AppNav.openPlayer`); `s.codeHelp`; `s.trendingSearches` + `s.trendingTerms` chips; `s.browseGenres` grid (genre art tiles) → filter by genre (`catalog.byGenre`); results: `s.seriesHeader`, `s.episodes`; empty `s.noResults(q)` / `s.codeNotFound(code)`.
- `lib/screens/insta/from_insta_screen.dart` — `const FromInstaScreen({super.key, required this.episodeId})`. Design `FromInsta` (pure black).
  Close (→ pop, or `switchTab(home)` if first route), `s.fromInstagram`, `s.watchedPart1`, `s.titleWithPart(ep.titleFor(l), ep.partLabelFor(l))`, `s.dotJoin([genre.titleFor(l), formatDuration, s.appCode(code)])`, `KButton(label: s.playPart(ep.partLabelFor(l)))` → `AppNav.openPlayer(context, ep.id, replace: true)`, `s.skipSetupNote` (only if the viewer has no history), `s.alsoOnlyOnApp` + `s.fullSeries` → `openSeries`, next episodes `s.partTitle(part, title)` (part = `ep.partLabelFor(l)` or `s.partN(n)`).
  Unknown id → `s.episodeNotFound`.
- `lib/screens/insta/reel_code.dart` — `const ReelCodePrompt()` row (`s.cameFromInstagram` / `s.enterReelCode`) on Interests and on Home while `prefs.history` is empty;
  `openReelCode(context)` → sheet (`s.reelCodeSub`, field `s.reelCodeHint`, `KButton(label: s.openStory)`, errors `s.notACode` / `s.codeNotFound(code)`, one catalog refresh before "not found") → `AppNav.openReelCode` (finishes setup if needed, then FromInsta).

### C. Series + Player + NextUp + AdBreak
- `lib/screens/series/series_screen.dart` — `const SeriesScreen({super.key, required this.seriesId})`. Design `Series`.
  Poster header (Hero `HeroTags.series`), back, trailer chip `s.trailer('0:45')` (if `hasTrailer`), badges `ExclusiveBadge(s.premiumExclusiveBadge)` (gold, if `exclusive`), `s.appOnlyBadge`, `s.newEpDailyBadge`, `KText.display` title, meta `s.dotJoin([s.episodesCount(catalog.episodeCount(series)), s.minEach, s.viewsCount(views)])` (+ `s.exclusiveSeriesNote` for exclusive series when not Premium),
  `KButton(label: resume? s.continueEpisode(n) : s.playEpisode(1))` → `openPlayer(catalog.resumeEpisode(id, prefs))`, actions `s.myList` (toggle, toast `s.addedToMyList/removedFromMyList`), `s.download` (downloads the series' unlocked mp4s / `s.downloaded`), `s.share` → `AppNav.showShareSheet(first/resume ep)`.
  `s.episodes` list: thumb + `s.numberedTitle(n, title)` + `s.dotJoin([duration, state])` where state = `s.watched` / `s.timeLeft(...)` / `s.free` / `s.premiumOrAd` / `s.premiumOnlyLabel`; tap → `AppNav.openPlayer` (it handles locks).
- `lib/screens/player/player_screen.dart` — `const PlayerScreen({super.key, required this.episodeId})`. Design `Player` (pure black).
  Vertical `PageView` over `catalog.episodesOf(ep.seriesId)` starting at the episode; swipe up = next (page switch on scroll end, never mid-drag; next token at once, next video after ~5 s of playback with 20 s downloaded ahead, or in the last 25 s; prev/current/next kept, current/next on low-RAM); locked page → `AppNav.showUnlockSheet` (swipe back if refused).
  Top: close `s.closePlayer`, series title + `s.episodeOf(n, catalog.episodeCount(series))` (tap → series page). No language toggle (English only). Center tap = play/pause (`s.pause`/`s.play`); double-tap = `prefs.like(ep.id)` + heart pop 135 % / 300 ms. Right rail: likes `s.compactCount(ep.likes + (liked?1:0))`, `s.save` (My List), `s.share`, `s.episodes` (sheet with list). Bottom: `s.appOnlyBadge`, title, summary with `s.more`/`s.less`, progress bar (saffron) `s.positionOf(pos, dur)`, hint `s.swipeUpFor(n+1)`.
  Progress: `prefs.saveProgress(ep.id, pos)` ~1/s. At end: `prefs.markCompleted(id)`, `ads.onEpisodeCompleted()`, show `NextUpOverlay`. On play-next: `if (context.read<AdService>().breakDue) await AppNav.openAdBreak(context, next.id);` then go to next page. Errors: `s.videoError` + `s.retry`. Wakelock on while playing.
- `lib/screens/player/next_up_overlay.dart` — `const NextUpOverlay({super.key, required this.finished, required this.next, required this.autoplay, required this.onPlayNext, required this.onClose, this.onShare})`. Design `NextUp`.
  `s.episodeComplete(n)`, cliffhanger `finished.cliffhangerFor(l)`, `s.findOutNext`, next card `s.upNextEpisode(n)` + title + duration, 3 s ring (`KMotion.autoplay`) `s.playingIn(sec)`, `s.cancel`, `s.playNow`; share prompt `s.lovedItStatus` + `s.statusTargets` → `onShare`; sponsored native ad row (`ads.createNativeAd(templateType: TemplateType.small)`, label `s.adBadge`/`s.sponsored`); `next == null` → `s.allCaughtUp` / `s.newEpisodeTomorrow`.
- `lib/screens/player/ad_break_screen.dart` — `const AdBreakScreen({super.key, required this.nextEpisodeId})`. Design `AdBreak` (pure black).
  On open: `await ads.showInterstitial()`; if it was shown → pop. If none loaded: show black screen `s.adBadge`, `s.shortBreak`, `s.skipIn(5)` → `s.skipAd`, a medium native ad (`createNativeAd`) in the 9:16 area, up-next card `s.upNextLower(n)` + title, `s.watchWithoutAds` → `AppNav.openPremium`. If no native ad either → pop immediately. Always pop when done (the player continues).

### D. Money + Share
- `lib/screens/money/unlock_sheet.dart` — keep `Future<bool> showUnlockSheet(BuildContext context, {required String episodeId})` (use `showKSheet<bool>`) and `class UnlockSheet { const UnlockSheet({super.key, required this.episodeId}); }`. Design `Unlock`.
  Poster thumb + `s.episodeLine(n, title)`, `s.unlockTitle`, sub = premiumOnly ? (exclusive ? `s.unlockExclusiveSub` : `s.unlockPremiumSub`) : `s.unlockSub`.
  Option 1 (only for `Gate.adOrPremium`): batch of 1 → `s.watchShortAd`, `s.unlockEpisodeFree(n)`; batch of n > 1 → `s.watchOneAd`, `s.unlockNextPartsFree(n)`; `KBadge(s.freeBadge)` → `ads.showRewarded()`; earned → `access.unlockWithAd(id)`, toast `s.unlockedToast` (`s.unlockedPartsToast(n)` for a batch), pop(true); not earned → `s.adNotFinished`; not ready → `s.adNotReady`.
  Option 2 (if `premium.available`): `s.getPremium`, `s.allEpisodesNoAds`, price `s.perMonth(plan.price ?? s.pricePlaceholder)` → `AppNav.openPremium`; pop(true) if premium afterwards. `s.notNow` → pop(false).
- `lib/screens/money/premium_screen.dart` — `const PremiumScreen({super.key})`. Design `Premium`. Pop with `true` when Premium.
  Collage of posters, close, `s.kahaniPremium`, `s.premiumHeadline`, perks `s.perkAllParts/perkNoAds/perkExclusive/perkOffline`, plan cards (yearly default) `s.planYearly` + `s.bestValueSave(plan.savePercent)` + `s.perYear(price)`, `s.planMonthly` + `s.flexible` + `s.perMonth(price)` (gold border/goldSoft when selected), CTA gold `trialDays>0 ? s.startTrial(days) : s.subscribe` → `premium.buy(plan)`; footer `s.thenPrice(perYear/perMonth)`; `s.restorePurchases`; outcomes `s.welcomePremium`, `s.purchaseFailed`, `s.premiumUnavailable`, `s.nothingToRestore`; demo note `s.demoPremiumNote`.
- `lib/screens/share/share_sheet.dart` — keep `Future<void> showShareSheet(BuildContext context, {required String episodeId})` (use `showKSheet`) and `class ShareSheet { const ShareSheet({super.key, required this.episodeId}); }`. Design `Share`.
  `s.shareThisStory`, close, status preview card (poster + title + `ep.partLabelFor(l).isNotEmpty ? s.watchPartOn(part) : s.watchFullOn` + `s.kahaniApp` + `ShareService.displayLink`), `s.captionEditable` TextField prefilled `ShareService.captionFor(s, ep)`, media toggle `s.clip15s`/`s.poster` (clip only if `ep.clipUrl` non-empty), targets `s.whatsappStatus`, `s.instagramStory`, `s.whatsappChat`, `s.copyLink` → `share.share(...)`; `copied` → toast `s.linkCopied`; failed → `s.shareFailed`. Footer `s.linkNote`.

### E. Shorts
- `lib/screens/shorts/shorts_screen.dart` — `const ShortsScreen({super.key})` (tab body, pure black; the shell's tab bar turns black). Design `Shorts`.
  Vertical `PageView` of `catalog.shorts` with a native ad page at `isShortsAdSlot(i, AppConfig.shortsNativeAdEvery)` (map with `shortsClipIndex`; skip ad slots when `!ads.enabled`). Header `s.shortsTitle` + search icon (`s.search` → `AppNav.openSearch`). Rail: likes (`prefs.toggleLike(short.id)`, double-tap like), `s.save` (My List of `short.seriesId`), `s.share` (→ `AppNav.showShareSheet(short.episodeId or first ep)`). Bottom: `s.seriesEpisodeOf(series.titleFor(l), 1, catalog.episodeCount(series))`, title, caption, `KButton(label: s.watchFullStory(count))` → `AppNav.openShortsFullStory(context, short.seriesId)`.
  Play only when `shell.tab == AppTab.shorts` AND the route is on top (`routeObserver`/`RouteAware`); `pool.short(s)`; page switch on scroll end; next clip loads after ~2 s of the current one with 10 s (or the rest) downloaded ahead; a pause during the Android loop restart sticks (`pool.holdLoop`); hidden → only the current clip stays (none in the background).

### F. My List + Profile
- `lib/screens/library/my_list_screen.dart` — `const MyListScreen({super.key})` (tab body). Design `MyList`.
  Title `s.myListTitle`; segmented tabs `s.tabSaved / s.tabDownloads / s.tabHistory`.
  Saved: `prefs.myList` series → genre label `genre.labelFor(l)`, title, meta `s.epOfTotal(n, total)` (+ `s.newEpToday` if new today) or `s.notStarted(total)`, progress → `openSeries`.
  Downloads: header `s.downloadsSummary(count, s.fileSize(totalBytes))`; group by series `s.epsDownloaded(n, size)`; swipe/remove `s.remove`; tap → `openPlayer`.
  History: `prefs.history` → `s.watchedAgo(at, DateTime.now())`, progress; `s.clearHistory`. Empty states `s.emptySaved/emptyDownloads/emptyHistory` + `s.browseStories` (→ `AppNav.switchTab(home)`).
- `lib/screens/profile/profile_screen.dart` — `const ProfileScreen({super.key})` (tab body). Design `Profile`.
  Avatar initial (saffron circle), name `auth.displayName` (?? e-mail name ?? `s.yourAccount` when signed in, `s.guest` when not), `auth.email ?? auth.maskedPhone ?? s.signedInWith(provider)` or `s.signInToSave` + `s.signIn` (→ `AppNav.openLogin`; hidden when `!LoginScreen.offersSignIn(auth)`); Premium card (near-black, gold crown) `s.goPremium`, `s.goPremiumSub`, `s.tryFree` → `openPremium` (or `s.premiumActive` / `s.youArePremium`; hide if `!premium.available`).
  Streak card: `s.streakTitle(streak.current)` (0 → `s.streakStart`), `s.bestStreak(best)`, 7 dots `s.weekdayInitials` (filled = watched, dashed = today not yet).
  Settings (no language row — English only): `s.dailyReminder`/`s.reminderNote` `KToggle`, `s.autoplayNext`/`s.autoplayNote` `KToggle`, `s.darkMode`/`s.darkModeNote` (toggle dark/light, long-press or sheet for `s.themeSystem/themeLight/themeDark`), `s.inviteFriends`/`s.inviteNote` (system share `s.inviteMessage(AppConfig.shareBaseUrl)`), `s.helpFeedback` (mailto `AppConfig.supportEmail`), `s.privacySettings` (only if `await ads.privacyOptionsRequired()` → `ads.showPrivacyOptions()`), `s.signOut` and `s.deleteAccount` when signed in (confirm sheet `s.deleteAccountTitle` / `s.deleteAccountBody`, then `auth.deleteAccount()`, toast `s.accountDeleted` / `s.deleteAccountFailed`), `s.version('1.0.0')`.

## 4. Suggested split for 6 agents
1. Onboarding (A) · 2. Home + Search + FromInsta (B) · 3. Series + Player + NextUp + AdBreak (C) ·
4. Unlock + Premium + Share (D) · 5. Shorts (E) · 6. My List + Profile (F).

## Integration notes (after the screens were built)

- Strings that screens first defined privately now live in `lib/l10n/strings.dart`
  (e.g. `s.moreStories`, `s.recentSearches`, `s.trailerLabel`, `s.termsOfUse`, `s.autoRenewNote`).
  Add new copy there, never privately.
- Fixed design colours shared by several screens are `KAccent` in `lib/design/tokens.dart`.
- App version for Profile: `AppConfig.appVersion`.
- `package:material_ui/material_ui.dart` exports its own `Thumb`; import it with `hide Thumb` where our
  `Thumb` widget is used.
- All tabs share one route: wrap tab Heroes in `HeroMode(enabled: <this tab is visible>)`.
- Reusable rows: `EpisodeRow` / `EpisodeRowInfo` in `lib/screens/series/episode_row.dart`.

## Phase 2 notes (backend, anti-piracy)

- `VideoPool.episode/short` may throw `VideoAccessDenied` (server said 401/403): show `s.videoLocked`.
  `VideoServiceBusy` (429/503, already retried once) is NOT a lock: show the normal error + retry.
  `pool.watermarkOf(key)` tells whether the server asked for the viewer watermark.
- Wrap every on-screen story video in `SecureVideoGuard(active:, watermark:, userId:, child:)`
  (`design/widgets/secure_video.dart`): Android FLAG_SECURE while active, iOS capture blur, moving watermark.
  Player and Shorts already do. `userId` = `context.select<AuthService?, String?>((a) => a?.userId)`.
- `AdService.showRewarded(episodeId: id)` attaches AdMob SSV data; always pass the episode being unlocked.
- `DownloadService.localMedia(id)` (file or loopback HLS) replaces `localFile` for playback; `canDownload(ep)` is
  true for every episode when the backend is configured.
- `UserSyncService.reportView(id)` after 5 s watched (Player does it). `AuthService.userId` / `isAnonymous` /
  `validAccessToken()` for anything that calls Supabase as the viewer.
- The catalog is cached in files (`BlobStore`, app support dir), not SharedPreferences; `CatalogCache.read()` is async.
