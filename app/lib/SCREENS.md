# Screen contracts (for screen agents)

> **Free launch update, 15 December 2026.** Earlier screen designs below include removed features. The free app has no ad slots, ad breaks, paid badges, unlock or subscription routes. The launch flow starts with interests, a 13+ agreement and optional sign-in. Profile contains privacy controls and data deletion. For current layouts see the [responsive test](../test/responsive_matrix_test.dart). See the [current release checklist](../../docs/store/independent-audit/owner-checklist.md) and follow it for this release.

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
- **Motion:** use `Pressable` for every tap target (scale .97 + haptic via `KHaptics`), `KMotion.*`
  durations/curves, `showKSheet` for sheets, `Shimmer`+`Skeleton` for loading and `EmberSweep`
  for in-progress actions (never spinners), `KImage`/`Thumb` (200 ms fade-in). If `context.reduceMotion`
  → fades only. Hero tags: `HeroTags.episode(id)`, `HeroTags.series(id)`. See §0a (Jump Cut).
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

## 0a. Design system v4 — "Jump Cut", light edition (Dec 2026)

Spec: `REDESIGN_SPEC.md` + the owner's amendments (light default). Everything below is exported by
`design/widgets/widgets.dart` (which now also exports `theme.dart`, `perf.dart`, `haptics.dart`).
Live reference of every block: QA build, `?screen=gallery` (`&theme=dark`) → `lib/design/gallery.dart`.

**Theme.** New installs default to **light** (warm paper); a saved choice is kept; the dark-mode
row stays in Profile. Use `KahaniTheme.lightCached` / `darkCached` (built once).
**Stages:** only video contexts are always dark: Player, Shorts, NextUp, AdBreak and sheets over
video (Unlock sheet, `showKSheet(dark: true)`). Wrap them in `KStage(child:)`. Splash, Onboarding,
Series, FromInsta, Premium **follow the theme** (art-led hero fading into paper: `KScrim.fadeTo(c.bg)`).
Players/shorts/ads stay `Colors.black` under their chrome.

### Tokens (`design/tokens.dart`)
- `KahaniColors` (light | dark): `bg` #FFFBF6 | #0B0A09, `surface` #F5EFE7 | #171513,
  **`surfaceRaised`** #FFFFFF | #211E1B, `border` #E8DFD3 | #2E2A26, `ink` #17130F | #F6F1EA,
  `inkMuted` #6B635B | #A8A098, `primary` #A84A0A | #F08A3C (text-safe saffron), `onPrimary` white | #1B1712,
  `primarySoft` #FFEBDA | #3A2414, **`ember`** #F07A22 | #FF9A3D (GRAPHICS ONLY, never text),
  **`veil`** 72 % black, `gold` #F5C451 | #E8B93F (Premium only, never text on paper),
  **`goldText`** #8A6100 | #E8B93F (gold TEXT), `goldSoft`, `goldBorder`, `onGold`, `scrim`, `danger`,
  `toggleOff`, `cardShadow` (= `KShadows.soft` on light, empty on dark), getter `isLight`.
- `KAccent`: `saffronText` #A84A0A, new `goldText`, `emberOnVideo` #FF9A3D, `railDisc` (35 % black),
  `stageBlack` #0B0A09, `onPlay` #1B1712 (label on the play gradient). `shareGreen`, `heartRed`,
  `goldOnBlack`, `ctaOnVideo` unchanged.
- `KGradients.play` (saffron → marigold, 115°; dark label) — ONE gradient play per screen, lower half;
  `KGradients.gold` (Premium CTA on paper).
- `KShadows.soft` (search, pills, plan/settings cards), `.play`, `.gold`, `.art(tint, depth)`
  (art-tinted, `0 22 34 -20`). Static cards only, light only, never on animating rows.
- `KScrim.fadeTo(bg)` (poster → page), `KScrim.nextUpTint`.
- `KFonts.display = 'RozhaOne'`, `KFonts.displayWeight = w400` (never bold Rozha).
- `KText` new: `numeral` 64/60, `numeralCard` 44/42, `marquee` 30/36, `cliff` 26/32, `section` 26/32
  (all Rozha); `countdown` 17/20 tabular, `kicker` 13/18 +1.6 (UPPERCASE text), `kickerSmall` 12/16 +1.2
  (over video), `rail` 12/16, `button` 16/22, `badge` 13/18, `captionSoft` 14/20 italic, `tab` 13/18.
  `KText.forText(style, text)` → taller lines when the text has Devanagari; `KText.hasDevanagari(text)`.
- `KSpace.s10/s12`, `KRadius.poster` 16 / `sheet` 28 (lg 20, xl 24 for paper cards), `KSize.ctaHeight` 56,
  `tabBar` 64 (grows with text), `railButton` 48, `rowThumbW/H` 64×96.
- **Rozha rules:** only ≥ 26 sp, never in list rows/chips/buttons/over playing video, maxLines ≤ 2
  (cliff 4), text scale clamped to 1.15 → use `KDisplayText`. Rozha ships Latin + Devanagari, so
  Hindi titles render in Rozha's own Devanagari (fallback Noto Sans Devanagari).
- **Paper rules:** text ≥ 13 px on paper, AA pairs only, gold text = `goldText`.

### Motion, haptics, perf
- `KMotion` new: `micro` 160, `videoFade` 180, `reveal` 360, `expand` 380, `odometer` 300, `celebrate` 900,
  `staggerStep` 40 / `staggerMaxItems` 8, `kenBurns` 12 s, `emphasized`, `expandCurve`, `dragSpring`,
  `cardPressScale` 0.97.
- `KHaptics.selection/light/medium/heavy` — the only haptics (80 ms throttle, `enabled` flag). Grammar
  in `haptics.dart`. `Pressable` uses it (`onLongPressHaptic` = medium on long press).
- `KPerf.lowEnd` (low-RAM Android; set by `KPerf.init()` in main.dart, also sizes the image cache),
  `KPerf.ambient(context)` (Ken Burns / drift / sheen allowed), `KPerf.particles(n)`.
- No Timers in widgets: delays run on the widget's ticker. Nothing loops in a settled screen
  (`EmberSweep` and `Shimmer` only while loading).

### New widgets (signatures)
```dart
KStage({required Widget child})
KGrain({double intensity = 1, bool onDark = false})          // static film grain overlay (paper only)
KDisplayText(String text, {required TextStyle style, int maxLines = 2, TextAlign? textAlign, String? semanticsLabel, double maxScale = 1.15})
KStar({double size = 10, Color? color})                      // painted ✦
KMetaLine(List<String> parts, {required TextStyle style, int maxLines = 1, TextAlign? textAlign})
KEmber.glow(Color ember, {double alpha = .55}) → RadialGradient
KEmberGlow({required double size, double opacity = 1, Color? color})
EmberProgress({double value = 0, ValueListenable<double>? listenable, double height = 3, Color? trackColor,
  Color? fillColor, bool head = true, bool buffering = false, double radius = 2, bool onVideo = false})
EmberSweep({double height = 2, Color? color})                // replaces every spinner
EmberDot({double size = 8, int pulses = 3, Color? color})    // footprint 2×size (glow)
OdometerText(String text, {required TextStyle style, String? semanticsLabel, Duration duration = KMotion.odometer, TextAlign? textAlign})
int partNumberOf(Episode ep)
PartNumeral({required int number, PartNumeralSize size = card, int? rollFrom, Duration rollDelay = zero,
  Color color = Colors.white, Color? kickerColor, Color? barColor, bool shadow = false})   // enum PartNumeralSize { card, hero }
VeilReveal({required Widget child, required bool locked, bool showLock = true, double lockSize = 28,
  int shakeTick = 0, bool premium = false, bool lockDisc = false})
AnimatedLockGlyph({required bool open, double size = 28, Color color = Colors.white, double? progress})
ShakeX({required Widget child, required Object? trigger, double amplitude = 6})
PopIn({required Widget child, bool visible = true, Duration duration = 260ms, Duration delay = zero, Alignment alignment = center})
StaggerIn({required int index, required Widget child, String? onceKey, double rise = 16, Duration duration = KMotion.reveal, Duration step = KMotion.staggerStep})
KenBurns({required Widget child, double scale = 1.05, Duration duration = KMotion.kenBurns}); KenBurns.reset(GlobalKey<KenBurnsState>)
Sheen({required Widget child, required BorderRadius borderRadius, Duration firstDelay = 1 s, Duration every = 5 s, int maxRuns = 3})
KBurst.show(context, {required Offset globalPosition, required BurstKind kind})      // enum BurstKind { hearts, embers, gold }
CountdownRing({required Animation<double> progress, double size = 40, double stroke = 3, Widget? child, Color? color})
CountdownBorder({required Animation<double> progress, required double radius, required Widget child, double stroke = 3, Color? color})
PosterVideoStack({required String poster, required Widget? video, required bool showVideo, int? posterCacheWidth, BoxFit fit = cover, Alignment alignment = center})
PosterBlur({required String source, Color tint = KScrim.nextUpTint})                // the ONLY blur
enum SpineState { watched, current, open, ad, premium, upcoming }; enum SpineLine { none, done, todo, batch }
SpineNode(SpineState state, {double? size, bool? onDark})
SpineGutter({required SpineState node, SpineLine above = none, SpineLine below = none, double width = 32, double nodeAlignY = 0})
ThreadStop({required String label, required SpineState state})
StoryThread({required List<ThreadStop> stops, bool animate = true, bool onDark = true, String? semanticsLabel})   // onDark: false on paper
TicketBorder({double radius = 10, double notch = 5, BorderSide side = none})        // OutlinedBorder
CodeTicket(String code, {bool matched = false, bool onDark = false, CodeTicketSize size = small})   // small 24 dp, medium 32 dp
StreakFlame({double size = 20, bool lit = true, int flickerTrigger = 0})
KSegmented({required List<String> labels, required int index, required ValueChanged<int> onChanged, double height = 48, bool onDark = false})
KRefresh({required Future<void> Function() onRefresh, required Widget child})
KRefreshSliver({required Future<void> Function() onRefresh})   // first sliver of a bouncing CustomScrollView: same indicator, rides in a gap above the content
AmbientDrift({required Widget child, Duration period = 28 s, double zoom = 0.05})   // Home hero: slow paint-driven drift (~24 fps), stops when not painted; still unless KPerf.ambient
KahaniLogoFill({required double height, required Animation<double> fill})
KPlayButton({required VoidCallback? onTap, required String semanticLabel, double size = 64, bool glow = false, bool shadow = true})
ResumeCard({required String image, required String eyebrow, required String title, required String meta,
  required double progress, required VoidCallback? onTap, required String playLabel, VoidCallback? onPlay, Object? heroTag, String? semanticLabel})
KArtTint.cached(source) / KArtTint.resolve(source) → Future<Color?>
ArtShadow({required String source, required Widget child, BorderRadius borderRadius = 20, double depth = 1})
KImage.cacheWidthFor(BuildContext, double logicalWidth) → int   // DPR capped at 2; use for EVERY KImage/Thumb/precache
KImage.posterVariant(url, px) → String?   // uploaded poster: ≤288 px decodes use <hash>_w240.webp, else <hash>_w720.webp (original = fallback)
KImage.precacheUrls(context, urls, {required int width}); KImage.retryFailed()
KButton(..., VoidCallback? onTapDown)      // finger down on an enabled CTA (Play CTAs: NetWarmup.warmTapDown)
NetWarmupTicker()..visible = bool; .dispose()   // NetWarmup.warm() every NetWarmup.interval while a player / Stories is visible
// Player + Stories chrome (lib/screens/player/player_chrome.dart, exported by video_chrome.dart):
ChromeController()  // playing / peek / paused / scrubbing / sheetOpen; pause(), play() (1 s linger), peek(d), hide(), touch(), scrubStart/End(), sheetOpened/Closed(), showsControls
ChromeLayer({required ChromeController controller, required Widget child, bool force = false}); ChromeFade({required bool visible, required Widget child, Duration? fadeIn, Duration? fadeOut})
chromePinned(context) → bool (screen reader on); A11yTimeouts.warmUp() / .scaled(d); PlayerSystemUi.set(holder, immersive); stableVideoPadding(context)
PlayerSession.cleanView / .speed   // player session-wide (Stories keeps Clean view per reel)
VideoTapSurface({onTap, onDoubleTap(Offset), onLongPressStart/End, semanticLabel, semanticTapHint, semanticActions})
VideoActionColumn / VideoActionButton({icon, onTap, semanticLabel, count, toggled})
VideoProgressTracker(vsync)..bind(controller) → .fraction/.second; VideoHairline({fraction, loading, height}); VideoScrubLine({progress, onSeek, onPreview, enabled, loading, left, right, onScrubStart/End}); VideoSeekBar({progress, onSeek, onPreview, enabled, loading, onScrubStart/End}); videoScrubBottom(context); videoScrubTarget(duration, f); videoCanPreview(value, at); VideoWatchClock
VideoDim, VideoPlayGlyph, VideoCloseButton, VideoBandLabel, VideoNextPill({label, onTap})   // the Next pill warms the media socket on tap-down
videoPausedScrim / videoPausedScrimHeight, videoIconShadows, videoScrubStripHeight, videoHairlineInset, videoBandInset, videoScrubEndGuard
showVideoOptionsSheet(context, {speed, onSpeed, cleanView, onCleanView, onReport})
videoFrameRect(Size), captionZone(Rect), captionZoneFraction, wholeVideoCropTolerance (0.02)
```

### Changed shared widgets (same APIs, new look)
- `KButton`: pill shape; new variants `outline`, `video` (ctaOnVideo + white), `play` (THE gradient
  CTA); `gold` is a gold gradient + glow on paper; height ≥ 56 → `KText.button`; `busy` = label pulse
  + ember sweep.
- `KBadge`: 13/18 text, 8 dp corners (`compact: true` = old 11/14 for tight spots over video).
- `KChip`: 14/20, 16 dp padding, 180 ms fill crossfade. `StreakBadge(label, onTap, count)`: white
  pill + soft shadow, ember flame, rolling `count`. `PremiumPill`: gold + glow + one sheen.
- `SectionHeader(title, actionLabel, onAction, padding, gap, caption)`: Rozha 26/32 title
  (22/28 under 340 dp), optional italic `caption` (shown only when it fits), "See all" 14/20.
  `slopAbove(gap)` now uses the 32 dp title line (`SectionHeader.titleLine`).
- `Thumb`: ember progress bar; new `locked`, `lockPremium`, `lockSize` (veil + lock, wipes on
  unlock; semantics add `s.lockedLabel`) and `artShadow` (paper only). `ProgressLine` is legacy.
- `KImage.defaultPlaceholder` warm charcoal #1E1B18. `Shimmer` warm (#EFE7DC / #1E1B18);
  `Skeleton.card(width, height)` (20 dp corners).
- `KBottomSheet`/`showKSheet`: 28 dp corners, 36×4 handle, paper on light / `surface` on dark;
  `dark: true` → content wrapped in `KStage`; inputs on a surface sheet use `surfaceRaised`.
- `KTabBar`: 64 dp + safe area, ONE sliding 56×32 `primarySoft` pill (280 ms), filled saffron active
  icon (pop), 13/18 labels (ink active), re-tap bounce, black on Shorts. `KTabItem.dot` → `EmberDot`
  (My List: a saved series has a part out today). `KToggle`: 200 ms overshoot knob.
- `KEmptyState(..., illustration: Widget?)`: custom illustration slot; title in Rozha.
- `SignInButton`: look unchanged (brand rules); busy adds an ember sweep along its bottom edge.
- `AppShell`: static `KGrain` over the paper tabs (not Shorts, not dark).

### Amendments to the contracts below
- Ground rules: "players/shorts/ads/end screens pure black" stays; **stages are always dark via
  `KStage`** (video contexts only, see above); everything else follows the theme (light default).
- Loading: **`Shimmer` + `Skeleton` for content, `EmberSweep` for in-progress actions; never spinners.**
- Every progress bar is `EmberProgress`. Every poster under video is `PosterVideoStack`.
- Unlock sheet: earned → `access.unlockWithAd`, in-sheet Seal Break + `SemanticsService.announce(s.unlockedPartsToast(n))`,
  pop(true) (no toast).
- NextUpOverlay: new optional `streakDay` (int?) param.
- VideoBackdrop: now takes `source` and uses `PosterBlur`.
- Prices: real prices always come from the store (RevenueCat). In demo mode (no store) show
  `AppConfig.demoPrices` (`monthly` ₹199, `yearly` ₹999, `yearlyPerMonth` ₹83, `savePercent` 58,
  `trialDays` 7) with `s.perMonth / perYear / perMonthApprox / bestValueSave / trialThenYearly`.
- New strings (strings.dart, "redesign v4" block): `partWord, threadOnInstagram, threadNow,
  part1OnInstagram, watchedOnInstagramKicker(n), watchedOnInstagram, partsAlreadyHere(partNumbers) (a range only when the visible parts are consecutive),
  readyToPlay, gettingReady, nextPartReady(n), swipeUpShort, oneAdUnlocks(n), appOnlyFromHere,
  partsUnlocked(n), unlockPartN(n), lockedLabel, streakDayN(n), streakMilestone(n), daysToFlame(left,goal),
  sharedToast, copied, remindMe, genreForYou(genre),
  gettingStories, trialThenYearly(days), perMonthApprox(price), premiumParts`.
  `s.fromInstagramRow` now reads "Part 2s from Instagram".
- Home order (light edition): compact Today's Pick hero (~250 dp) → `ResumeCard` "Continue watching"
  (only when something is in progress) → "Part 2s from Instagram" (giant "2" + `CodeTicket`) →
  New tonight → genre rows.
- Horizontal shelves with `artShadow`/`ArtShadow` cards: give the list `clipBehavior: Clip.none` (or
  bottom padding) and top-align the cards, or the shadow is clipped.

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
`ShareService.linkFor(ep) → Uri?` (`<SHARE_BASE_URL>/k482`; no SHARE_BASE_URL → `AppConfig.storeUri`, caption adds the app code; else null), `ShareService.displayLink(uri)` ("kahani-links.x.workers.dev/k482"),
`ShareService.captionFor(s, ep)` (cliffhanger + "Watch Part 2 free on Kahani: link"),
`share(target: ShareTarget.whatsappStatus|instagramStory|whatsappChat|copyLink|system, caption:, link:, episode:, media: ShareMedia.clip|poster|none) → ShareOutcome.shared|copied|dismissed|failed`.

### InstallHandoff (`lib/services/install_handoff.dart`)
First open after installing from a share link (backend/cloudflare-links): `handoff.run(newViewer: !prefs.onboardingDone)` → `kahani://` link or null, once per install.
Android checks the Play Install Referrer (`kahani_code=K482` / `kahani_ep=<id>`, channel `kahani/install`, `InstallReferrer.kt`). On iPhone the viewer can paste the copied Kahani link into Reel code or reopen the share page. There is no automatic clipboard read.
main.dart hands the link to `DeepLinkController.handle`; `links.waitFor(...)` makes `AppNav.afterSplash` wait for it (max 5 s). Pure parsers: `linkFromInstallReferrer`, `linkFromClipboard`.

### Analytics (`lib/services/analytics.dart`) and CrashReporting (`lib/services/crash_reporting.dart`)
One-liners anywhere: `Analytics.I.episodeStart(ep)`, `.episodeComplete(ep)`, `.adUnlock()`, `.interstitialShown()`, `.paywallView()`,
`.premiumPurchase('yearly')`, `.share(target.name)`, `.searchCodeUsed()`, `.fromInstaOpen('link'|'code')`. Queued in SharedPreferences,
sent to the `track` function on pause / every 5 min (if anything waits) / at 200 events; off without a backend and in tests (`Analytics.I` is a no-op until main.dart installs it).
`CrashReporting.init()` (after runApp): Crashlytics only when google-services.json / GoogleService-Info.plist are in the build.

### VideoPool (`lib/services/video_pool.dart`)
`await pool.episode(ep, startAt: prefs.positionOf(ep.id))` → initialised controller (uses the offline file if downloaded);
`pool.short(short)` (looping); `pool.prefetchEpisode(next)` / `prefetchShort` (token only, right away); `prefetchShorts(upcoming)` (Shorts feed: ~10 tokens per `video-token` call);
`pool.preloadEpisode(next)` / `preloadShort(s)` (video, once the current one is `VideoPool.readyForNext`: ready with 6 s downloaded ahead); Android adds `ik=1` to signed HLS URLs (inline AES key; never iOS / offline); `pool.keepOnly({ids...})`
(keys: episode id, or `VideoPool.shortKey(short.id)`); `pool.peek(key)`, `pool.whenReady(key)`, `pool.pin(key)` (on screen:
never evicted), `pool.release(key)`, `pool.pauseAll()`. Max 3 alive (LRU), 2 when `pool.lowMemory`. A release before
ready throws `VideoReleased` (ask again if still on screen; never show it). Init times out after 45 s (one more 45 s while it is still downloading).
Do NOT dispose pool controllers yourself; call `keepOnly`/`release` in dispose.
Wrap video in `RepaintBoundary`; screen awake only while playing: `PlaybackWakelock.set(this, playing)` (`player/video_chrome.dart`).

### Helpers
`formatDuration(Duration)` → "1:48" (`lib/state/rules.dart`), `s.compactCount(n)` → "2.1L"/"12K", `s.fileSize(bytes)`,
`s.timeLeft(duration)`, `s.watchedAgo(at, now)`, `normalizeAppCode(text)`, `isShortsAdSlot(index, every)`,
`shortsClipIndex(index, every)`, `AppConfig.*` (`lib/config.dart`: `shortsNativeAdEvery`, `freeDownloadLimit`, `supportAddress`, `supportMailto()`, `termsUri`, `privacyUri` — null when the dart-define is missing or malformed, and the app then hides that link; `missingLegalConfig`).
`routeObserver` (routes.dart) + `RouteAware` to pause video when covered.

## 2. AppNav (`lib/app/routes.dart`)

```dart
AppNav.afterSplash(context)                // Splash → (deep link → Home+FromInsta) | Interests | Home
AppNav.afterInterests(context)             // → Login after picks and confirmation. Skip goes to Home after confirmation.
AppNav.finishOnboarding(context)           // Login done / "Later" → Home (clears stack)
AppNav.openLogin(context) → Future<bool>   // from Profile
AppNav.switchTab(context, AppTab.shorts)   // AppTab.home|shorts (= Stories tab)|myList|profile (lib/app/shell.dart)
AppNav.openSeries(context, seriesId)
AppNav.openSearch(context, {query, genreId})
AppNav.openPlayer(context, episodeId, {replace = false})   // shows Unlock sheet first if locked
AppNav.continueStory(context, episodeId)                   // Stories CTA: next part in the player, else the series page
AppNav.storyContinuation(catalog, access, episodeId)       // that next part (playable), or null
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
  Setup offers Skip, a step indicator, a heading, a reel link and a responsive genre grid with two columns at narrow widths or large text.
  Choose a genre to enable Continue. Both Continue and Skip call `confirmLegal`. Continue saves the selection and opens Login. Skip completes setup and opens Home.
  The first-run notice links to both legal pages. Only the I agree action stores acceptance. Dismissing it returns to setup.
- `lib/screens/onboarding/legal_notice.dart` — `confirmLegal(context)` presents a scrollable 13+ agreement before normal or linked entry. It stores `legal_accepted_v3` only on acceptance. It asks teens to review the terms with a parent or guardian. No date of birth is collected. Optional usage data is a separate switch in Profile.
- `lib/screens/onboarding/login_screen.dart` — `const LoginScreen({super.key, this.onboarding = false})`. Design `Login`.
  Default (`AppConfig.phoneLogin` false): back, `s.later`, `s.stepOf(2,2)` (only when onboarding), `s.loginTitle`, `s.socialLoginSub`, three benefit rows (`s.loginBenefitList/Premium/Private`), then `SignInButton` (`design/widgets/sign_in_buttons.dart`): **Apple first, iPhone only** (`s.continueWithApple`; App Store 4.8), then Google (`s.continueWithGoogle`; `LoginScreen.showGoogle(auth)`: hidden in release builds when not set up, shown in debug so the tap explains), same size, labels wrap to 2 lines at large text; busy = the tapped button dims, all disabled; error note under the buttons; demo note `s.demoSignInNote`; terms footer.
  `PHONE_LOGIN=true`: `s.loginSub`, `s.mobileNumber`, `s.countryCode`, hint `s.phoneHint`, `s.otpNote(auth.codeLength)`, `s.sendCode`, `s.or`, the same provider buttons, `s.termsPrefix/terms/and/privacyPolicy/termsSuffix` (links → `AppConfig.termsUri/privacyUri`; a missing one is plain text). Tests can force it with `LoginScreen.debugPhoneLogin`.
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
  Back, autofocus field `s.searchFieldHint`, debounce 150 ms, `catalog.search(q)`; code match card `s.appCodeMatch` (+ `KButton(label: s.play)` → `AppNav.openPlayer`); `s.codeHelp`; `s.suggestedSearches` with up to four released series from the current genre or catalog; `s.browseGenres` grid (genre art tiles) → filter by genre (`catalog.byGenre`); results: `s.seriesHeader`, `s.episodes`; empty `s.noResults(q)` / `s.codeNotFound(code)`.
- `lib/screens/insta/from_insta_screen.dart` — `const FromInstaScreen({super.key, required this.episodeId})`. Design `FromInsta` (pure black).
  Close (→ pop, or `switchTab(home)` if first route), `s.fromInstagram`, `s.watchedPart1`, `s.titleWithPart(ep.titleFor(l), ep.partLabelFor(l))`, `s.dotJoin([genre.titleFor(l), formatDuration, s.appCode(code)])`, `KButton(label: s.playPart(ep.partLabelFor(l)))` → `AppNav.openPlayer(context, ep.id, replace: true)`, `s.skipSetupNote` (only if the viewer has no history), first-run agreement checked before opening this route, `s.alsoOnlyOnApp` + `s.fullSeries` → `openSeries`, next episodes `s.partTitle(part, title)` (part = `ep.partLabelFor(l)` or `s.partN(n)`).
  Unknown id → `s.episodeNotFound`.
- `lib/screens/insta/reel_code.dart` — `const ReelCodePrompt()` row (`s.cameFromInstagram` / `s.enterReelCode`) on Interests and on Home while `prefs.history` is empty;
  `openReelCode(context)` → sheet (`s.reelCodeSub`, field `s.reelCodeHint`, `KButton(label: s.openStory)`, errors `s.notACode` / `s.codeNotFound(code)`, one catalog refresh before "not found") → `AppNav.openReelCode` (finishes setup if needed, then FromInsta).

### C. Series + Player + NextUp + AdBreak
- `lib/screens/series/series_screen.dart` — `const SeriesScreen({super.key, required this.seriesId})`. Design `Series`.
  Poster header (Hero `HeroTags.series`), back, trailer chip `s.trailer('0:45')` (if `hasTrailer`), badges `ExclusiveBadge(s.premiumExclusiveBadge)` (gold, if `exclusive`), `s.appOnlyBadge`, `s.newEpDailyBadge`, `KText.display` title, meta `s.dotJoin([s.episodesCount(catalog.episodeCount(series)), s.minEach, s.viewsCount(views)])` (+ `s.exclusiveSeriesNote` for exclusive series when not Premium),
  `KButton(label: resume? s.continueEpisode(n) : s.playEpisode(1))` → `openPlayer(catalog.resumeEpisode(id, prefs))`, actions `s.myList` (toggle, toast `s.addedToMyList/removedFromMyList`), `s.download` (downloads the series' unlocked mp4s / `s.downloaded`), `s.share` → `AppNav.showShareSheet(first/resume ep)`.
  `s.episodes` list: thumb + `s.numberedTitle(n, title)` + `s.dotJoin([duration, state])` where state = `s.watched` / `s.timeLeft(...)` / `s.free` / `s.premiumOrAd` / `s.premiumOnlyLabel`; tap → `AppNav.openPlayer` (it handles locks).
- `lib/screens/player/player_screen.dart` — `const PlayerScreen({super.key, required this.episodeId})`. Design `Player` (pure black).
  Vertical `PageView` over `catalog.episodesOf(ep.seriesId)` starting at the episode; swipe up = next (page switch on scroll end, never mid-drag; next token at once, next video as soon as the current one is ready with 6 s downloaded ahead (`VideoPool.readyForNext`, the same rule on low-RAM phones) or in its last 25 s; next sharp poster (w720) only after the current first frame; prev/current/next kept, current/next on low-RAM; `NetWarmupTicker` keeps the media socket warm while visible); locked page → `AppNav.showUnlockSheet` (swipe back if refused).
  **Immersive by default** (shared pieces in `player/player_chrome.dart`, exported by `video_chrome.dart`): while playing only the video, a 2 dp `VideoHairline` inside the 32 dp `VideoScrubLine` strip (strip bottom at `videoScrubBottom`: above the safe area and the system gesture area; hidden by Clean view). **Scrub while playing** (Reels / Shorts): a horizontal drag on the strip (vertical swipes still turn the page) or a tap seeks; dragging grows the line to 4 dp with a 14 dp thumb and `s.positionOf` ("0:42 / 1:24", tabular) above it, a light haptic at start and end, the controls stay hidden, the part pauses for the drag (live frames only within the downloaded buffer, `videoCanPreview`, at most every 200 ms) and plays on after a precise seek on release; a scrub never lands in the last 0.5 s (`videoScrubTarget`), end detection / next pill / preload ignore preview positions, and the view counts at 5 s actually watched (`VideoWatchClock`), never at a scrub past 0:05 and, for 2.5 s at each part's start, `s.dotJoin([series, s.partOf(n, total)])`; status/nav bars hidden (`PlayerSystemUi`, immersiveSticky; back on pause, cover, end, dispose). Once per install `s.videoFirstHint` (3 s or until a tap; `UserPrefs.videoHintSeen`). Nothing in `captionZone(videoFrameRect(size))` (top 22 % of the frame) while playing. Gestures (`VideoTapSurface`): tap acts at once = pause + show everything / play (controls linger `KMotion.chromeLinger` 1 s, then fade 200 ms); a second tap within 250 ms / 40 dp undoes it, clears the screen and likes (`prefs.like` + hearts); hold = 2× (pill in the bottom band); swipe = next/previous part; screen readers: "Story video" + Like / `s.nextPart` / `s.previousPart` actions. Paused (`ChromeController`/`ChromeFade`: hidden = no hit test, no semantics, offstage): 20 % dim, 64 dp play glyph, top-left close `s.closePlayer` (the only control allowed in the caption zone), 220 dp `videoPausedScrim`, then bottom up (never in the caption zone; when it does not fit, the block scrolls inside its box so tap areas stay 48 dp): compact `VideoActionColumn` (Like with count `s.compactCount`, labels `s.likeWithCount`/`s.liked`; `s.save`/`s.saved`; `s.share`; `s.moreOptions` → `showVideoOptionsSheet`: speed 1–2×, `s.cleanView`, `s.reportProblem` mail), series · `s.partOf` (tap → series page) + `s.partN(n+1)` chip (= swipe up), `s.episodes` chip (sheet), summary 1 line + `s.more` (up to 5 lines + `s.less`), `VideoSeekBar` (4 dp, 12 dp handle, 48 dp tap area, times at both ends, drags like the playing line: 14 dp thumb + time bubble, pause-during-drag, same seek rules; slider semantics `s.timeOf`, 5 s steps). Screen reader on (`accessibleNavigation`): controls never hide. Near the end (max(85 %, last 12 s)): `VideoNextPill` `s.nextPartShort(n+1)`, no countdown. **Loading** (the one video exception to "never spinners"): `VideoLoadingRing` (38 dp ring, white 85 %, on a 56 dp 40 % black disc, centred on the frame, never in the caption zone, no hit test, live region `s.videoLoading`; a still ring with reduce motion) while initialising (after `videoLoaderDelay` 280 ms), ready without a first frame (`videoFrameWaitDelay` 1.2 s) or stalled after it (`videoStallDelay` 400 ms), plus the hairline's ember sweep; hidden while paused. **Ready but not playing forward for `videoFirstFrameTimeout` (12 s)** (`VideoProgressWatch`; a load still on its way or a buffering download that grew in the last 12 s gets another 12 s, the pool's own load timeout ends a load that never gets ready) or a player error: one retry via `pool.episode(ep, fresh: true)` (new token, no `ik=1` for that video; `stalled: true` from the watch: two stalled videos switch `ik=1` off for the session), then the card `s.videoError` + `s.retry`; a tap anywhere retries too (not on `s.episodeNotFound`). App lifecycle `inactive` (Android's "Viewing full screen" confirmation, the shade, dialogs) is not background: the story keeps playing and the bars stay hidden.
  Progress: `prefs.saveProgress(ep.id, pos)` ~1/s. At end: `prefs.markCompleted(id)`, show `NextUpOverlay`. On play-next: go to the next page (no ad breaks in the free build). Errors: the card above (`s.videoError` + `s.retry`). Wakelock on while playing.
- `lib/screens/player/next_up_overlay.dart` — `const NextUpOverlay({super.key, required this.finished, required this.next, required this.autoplay, required this.onPlayNext, required this.onClose, this.onShare, this.streakDay, this.morePartsComing = false})`. Design `NextUp`.
  With a next part: the frozen last frame dimmed 30 % (`KScrim.endFrame`) and a compact bottom card: thumbnail, `s.partTitle(s.partN(n), title)`, one-line cliffhanger `finished.cliffhangerFor(l)`, `s.cancel` → `s.backToSeries` (text button) and `s.playNow` (52 dp saffron) with the 5 s countdown (`KMotion.autoplay`) as a fill across it (reduce motion: static `s.playingIn(sec)`; screen reader: no countdown). Share prompt `s.lovedItStatus` + `s.statusTargets` → `onShare` and the streak pill only after Cancel / with autoplay off. `next == null` → `s.episodeComplete(n)`, `s.allCaughtUp` + the finished title, or `s.morePartsComing` when `Catalog.morePartsComing(finished)`; no countdown, no loop.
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

### E. Stories (the reels tab; code keeps the old "Shorts" names)
- `lib/screens/shorts/shorts_screen.dart` — `const ShortsScreen({super.key})` (tab body, pure black; the shell's tab bar turns black). Tab label `s.tabStories` ("Stories" / "कहानियाँ").
  Vertical `PageView` of `storyReels(catalog)`: one reel per series = `catalog.firstEpisode(seriesId)` (Part 1, the episode posted on Instagram; free-only / exclusive / scheduled filters already applied), newest Part 1 `publishAt` first, ties in series `sortOrder`. Uploaded `catalog.shorts` rows are NOT shown (they stay in the model for old data only). **Immersive by default** (shared pieces from `player/player_chrome.dart`; no header or search over the video, the tab bar says Stories and search lives on Home; system bars stay because the tab bar does). Playing: the video, the 2 dp line in a 32 dp `VideoScrubLine` strip right on top of the story bar (never next to the tab bar; scrubs like the player: drag / tap, controls stay hidden, no line in Clean view or while the controls show) and the **story bar** (`ValueKey('story-bar-series')` / `('story-bar-continue')`): 48 dp on 55 % black (radius 24), 16 dp from the sides, 8 dp above the tab bar; left the series name (14/22 w600, white 90 %, tap → `AppNav.openSeries`), right a saffron (`KAccent.ctaOnVideo`) pill `s.continuePart(n)` ("Continue · Part 2 ▶"; `s.continueShort` when it would squeeze the name below 96 dp; `s.continueStory` when only Part 1 is out; screen readers hear `s.continueStoryPart(n)` / `s.continueStory`) → `AppNav.continueStory(context, episode.id)` (Part 2 in the player; only Part 1 out → series page). The bar comes with the reel's first frame (fade `KMotion.storyBarIn` 200 ms, a cut with reduce motion; no delay, slide or sweep) and stays on errors. Once per install `s.videoFirstHint` above the bar (3 s; `UserPrefs.videoHintSeen`, shared with the player). Gestures (`VideoTapSurface`): tap acts at once = pause + controls / play (controls linger 1 s, then fade); a second tap within 250 ms / 40 dp undoes it and likes (`prefs.like` + hearts); hold = 2× (`s.fastForward2x` pill above the bar); swipe = next reel; screen readers: `s.storyVideo` + Like action. Paused (`ChromeController`/`ChromeFade`): 20 % dim, 64 dp play glyph, 220 dp `videoPausedScrim`, and above the bar (never in `captionZone(videoFrameRect(pageSize))`; when it does not fit, the block scrolls inside its box, so tap areas stay 48 dp and text keeps its size): title (1 line, tap → series) + caption (1 line) with `s.more` (title ≤3, caption ≤5 lines, `s.less`) beside the compact `VideoActionColumn` (like with count `s.likeWithCount`/`s.liked`; `s.save`/`s.saved` = My List of `episode.seriesId`; `s.share` → `AppNav.showShareSheet(episode.id)`; `s.moreOptions` → `showVideoOptionsSheet`: speed (`PlayerSession.speed`), `s.cleanView`, `s.reportProblem`), then `VideoSeekBar` just above the bar. A sheet opened from the controls closes back onto the pause. Clean view (per reel, from "⋯"; the next reel starts with its bar again; the player's session-wide `PlayerSession.cleanView` does not apply here): hides the bar and the line while playing; from 85 % of the reel the Continue pill alone fades back; a tap still shows everything. Screen reader on: controls never hide. Empty: `s.noStoriesYet` + Retry.
  Playback = the episode path: `pool.episode(ep, startAt: prefs.positionOf(ep.id))` (pool key = episode id, `video-token` kind `episode`, offline copy when downloaded), `pool.prefetchEpisode(next)` on settle, `pool.preloadEpisode(next)` once the current reel is ready with 6 s (or the rest) downloaded ahead (`VideoPool.readyForNext`, same rule on low-RAM phones, which keep 2 players); the next reel's page draws its small w240 poster until the current reel shows its first frame, then the sharp w720 one (also precached then); `NetWarmupTicker` warms the media socket while the tab is visible, and the Continue pill warms it on tap-down. Watching counts as watching Part 1: from 5 s actually watched (`VideoWatchClock`; a scrub never counts) `Analytics.episodeStart` + `reportView` and `prefs.saveProgress` (also on leaving), at the end `prefs.markCompleted` + `Analytics.episodeComplete`, then the reel loops. Play only when `shell.tab == AppTab.shorts` AND the route is on top (`routeObserver`/`RouteAware`); page switch on scroll end; hidden → only the current reel stays (none in the background). Loading: the same `VideoLoadingRing` and an ember sweep on the 2 dp line (also before the player exists); ready but not playing forward for 12 s **from when its player is ready** (same rule as the episode player; a scrub, a pending retry or a growing download never counts) → one `fresh` retry (its pool slot released first, so a new player); a ready player the platform is not playing (audio focus) is asked to play once more, then shown paused, never an error. Load and player errors (token, player) retry on their own after 1 s, then 3 s (network-only failures keep the token; the counter restarts once the new player plays forward), a start-up timeout does not (the pool already waited and extended), then `s.videoErrorTapRetry` with a short code under it (`playbackErrorCode`: `E-TOKEN: <status|timeout|net>`, `E-INIT-TIMEOUT`, `E-PLAYER: <ExoPlayer code> [HTTP status]`, `E-STALL`, `E-RELEASED`; `PlaybackDiagnostics.report`: `debugPrint` "Playback failed …", plus `video_error` analytics and a non-fatal crash report only with the usage-data opt-in); no card here; tap anywhere retries; coming back to a failed reel (tab, route, app) retries by itself. Whole frame on phones (`showWholeVideo`): poster and video both fill exactly `videoFrameRect(pageSize)` (the video never uses its reported size, which can be a first lower quality or unknown; a wide video shows whole inside it). QA: `?screen=stories` (or `shorts`).

### F. My List + Profile
- `lib/screens/library/my_list_screen.dart` — `const MyListScreen({super.key})` (tab body). Design `MyList`.
  Title `s.myListTitle`; segmented tabs `s.tabSaved / s.tabDownloads / s.tabHistory`.
  Saved: `prefs.myList` series → genre label `genre.labelFor(l)`, title, meta `s.epOfTotal(n, total)` (+ `s.newEpToday` if new today) or `s.notStarted(total)`, progress → `openSeries`.
  Downloads: header `s.downloadsSummary(count, s.fileSize(totalBytes))`; group by series `s.epsDownloaded(n, size)`; swipe/remove `s.remove`; tap → `openPlayer`.
  History: `prefs.history` → `s.watchedAgo(at, DateTime.now())`, progress; `s.clearHistory`. Empty states `s.emptySaved/emptyDownloads/emptyHistory` + `s.browseStories` (→ `AppNav.switchTab(home)`).
- `lib/screens/profile/profile_screen.dart` — `const ProfileScreen({super.key})` (tab body). Design `Profile`.
  Avatar initial (saffron circle), name `auth.displayName` (?? e-mail name ?? `s.yourAccount` when signed in, `s.guest` when not), `auth.email ?? auth.maskedPhone ?? s.signedInWith(provider)` or `s.signInToSave` + `s.signIn` (→ `AppNav.openLogin`; hidden when `!LoginScreen.offersSignIn(auth)`); Premium card (near-black, gold crown) `s.goPremium`, `s.goPremiumSub`, `s.tryFree` → `openPremium` (or `s.premiumActive` / `s.youArePremium`; hide if `!premium.available`).
  Streak card: `s.streakTitle(streak.current)` (0 → `s.streakStart`), `s.bestStreak(best)`, 7 dots `s.weekdayInitials` (filled = watched, dashed = today not yet).
  Settings (no language row — English only): `s.dailyReminder`/`s.reminderNote` `KToggle`, `s.autoplayNext`/`s.autoplayNote` `KToggle`, `s.darkMode`/`s.darkModeNote` (toggle dark/light, long-press or sheet for `s.themeSystem/themeLight/themeDark`), `s.inviteFriends`/`s.inviteNote` ("Share Kahani with friends": plain sharing, **no reward** — App Store 2.3.1; system share `s.inviteMessage(AppConfig.inviteUrl)`), `s.helpFeedback` (mailto `AppConfig.supportMailto()`, hidden if no SUPPORT_EMAIL), `s.privacySettings` (only if `await ads.privacyOptionsRequired()` → `ads.showPrivacyOptions()`; Google UMP ad consent), `s.shareUsageData`/`s.shareUsageNote` `KToggle` (`prefs.shareUsageData`, off by default. Off means `Analytics.allowed` false and Crashlytics collection off, applied at start-up), `s.termsOfUse`/`s.privacyPolicy` (only when `AppConfig.termsUri`/`privacyUri` are set), `s.signOut` and `s.deleteAccount` when signed in, each with a separate confirmation before clearing local viewer data (confirm sheet `s.deleteAccountTitle` / `s.deleteAccountBody`, then `auth.deleteAccount()`, toast `s.accountDeleted` / `s.deleteAccountFailed`), `s.version('1.0.0')`.

## 4. Suggested split for 6 agents
1. Onboarding (A) · 2. Home + Search + FromInsta (B) · 3. Series + Player + NextUp + AdBreak (C) ·
4. Unlock + Premium + Share (D) · 5. Stories (E) · 6. My List + Profile (F).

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
