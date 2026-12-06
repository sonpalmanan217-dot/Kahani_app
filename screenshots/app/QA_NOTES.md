# Kahani app: design QA (web build, 390x844 @2x)

Every screen was captured from the real Flutter app (web build, demo mode) and
compared with the design export (`shots/<Name>.png`). `side_by_side/<Name>.png` puts
the design on the **left** and the app on the **right** (half scale).

## How to reproduce

```sh
cd app
flutter build web --profile --dart-define=KAHANI_QA=true
python3 -m http.server 8765 --directory build/web &
OUT=. PLAYWRIGHT=/path/to/node_modules/playwright node ../screenshots/app/capture.js   # all screens
```

`KAHANI_QA=true` compiles in a debug launcher (`lib/app/qa_screens.dart`): `?screen=<name>`
opens one screen directly (`splash, language, interests, login, home, series, player,
nextup, adbreak, unlock, premium, shorts, search, mylist, profile, frominsta, share`), plus
`&theme=dark`, `&lang=hi`, `&id=<episode or series>`, `&q=<search>`, `&video=1` (load the
real demo video instead of the poster), `&inset=<top px>`, `&bottom=<px>`. Without the
define, `QaScreens.enabled` is a const `false`, so none of it is in release builds.
It seeds a little demo state (3 interests, episodes 1 to 8 of Mahabharat watched, episode 9
in progress, 4 series in My List) so rows that depend on history have content.

Web runs in demo mode: ads, purchases (RevenueCat), FLAG_SECURE / capture channel, ATT,
downloads (path_provider) and native sign-in are all guarded with `kIsWeb` and turn into
no-ops. Mobile behaviour is unchanged.

## Fixes made in this pass

| Area | Difference found | Fix |
|---|---|---|
| All screens | Content sat 3 px low (QA simulated a 47 pt status bar; the designs use 44) | QA top inset is now 44 |
| Home | Section header ("From Instagram · Part 2s") was 44 px tall because of the "See all" tap target: rows were 10 px lower than the design | `SectionHeader` now places the 10 px gap inside the header, so "See all" keeps a tall tap area without pushing the row down |
| Tab bar (Home, Shorts, My List, Profile) | Saffron indicator bar always visible above the active tab; the designs have none | The indicator now only appears while gliding to a new tab (Motion guide #8) and then fades out |
| Series | Extra description paragraph (not in the design) pushed the CTA and list down 45 px; back button 4 px low; badge and meta line-heights 2 px short | Description removed, back button at 48 pt, badge 16.5 / meta 19.5 line heights |
| Player | Bottom chrome (rail, title, scrub bar) 20 px lower than the design on phones without a home indicator | Bottom spacing uses at least the design's 34 pt inset (48 / 96 / 200 px from the bottom); summary shows up to 3 lines before "More", like the design |
| Player / Shorts (QA only) | The demo sample video is landscape, so it letterboxed | QA shows the poster unless `&video=1` (real 9:16 videos fill the screen with `BoxFit.cover` already) |
| Next Up | Next-episode card and blurred background were missing in QA (tickers were frozen before the card rose in) | QA pre-caches the posters, lets the entry animation run, then freezes the countdown at "3" |
| Ad break | Header copy wrapped to 2 lines next to "Skip in 5"; bottom padding 16 instead of 32 | Tighter gap and letter-spacing; bottom padding at least 32 |
| Unlock sheet | 4 px gap before "Not now" (design 14), bottom padding 24 (design 36), title 4 px high | Matched |
| Login | Phone field and Google button 52 px (design 55 incl. border); label/note/"or" line heights 1 to 2 px short | Matched |
| From Instagram | Scrim band 127 px (design 170); "Also only on the app" header 44 px tall (list 10 px low); close button 2 px off | Matched (same "gap inside header" approach as Home) |
| Profile | Settings rows 57 px (design 52) | Row padding 6 px, so rows are 52 |
| Share | "WATCH THE FULL STORY ON" got cut off in the status card | Copy "WATCH FULL STORY ON", 2 lines allowed |
| Splash (QA) | The QA launcher re-launched itself instead of the splash | The QA route is only used once, for the first route; the splash holds in QA |

## Screen by screen (after fixes)

| Screen | Match | Remaining differences (intentional or data) |
|---|---|---|
| Splash | Exact | none |
| Language | Exact | none |
| Interests | Close (1 to 2 px) | none |
| Login | Close | Field is not auto-focused (no keyboard pop on first open), so its border is grey, not saffron. The terms line wraps to 2 lines (Flutter web text is about 3 % wider than Chrome's; on phones it fits) |
| Home | Close | Today's pick, Part 2 cards and the streak come from the demo catalog / state (design shows Karna's Last Gift, 7 days) |
| Home scrolled | Close | Shows the rows below the fold: Continue watching, Popular in Mythology, More stories |
| Series | Close | Episode list starts at episode 1 (the design shows a slice around episode 9); trailer chip says "Trailer" because the catalog has no trailer length |
| Player | Close | Centre pause button only shows when paused; like count / liked state is demo data |
| Next Up | Close | "Bhishma's Bed of Arrows" wraps to 2 lines (web text width, see Login); sponsored native-ad row only appears when AdMob returns an ad (none on web) |
| Ad break | Close | The 9:16 area shows the native ad when AdMob fills it; on web (no ads) the empty fallback card is shown. Skip countdown shown mid-way |
| Unlock | Exact | Price is "₹—" until the store returns real prices |
| Premium | Close | "save X %" appears once the store gives prices; demo-mode note, Restore purchases and the auto-renew text are below the fold (store requirements) |
| Shorts | Close | Series name is the full catalog name ("Ramayan: Ram Setu") |
| Search (K482) | Close | Field shows a clear (x) button while there is text (design shows a mic); code-match subtitle uses the full series name |
| My List: Saved | Close | Order is most recently added first; the design's broken images are a design-export artefact |
| My List: Downloads | Empty state | Downloads are not available on web; on phones the list groups downloads by series |
| My List: History | Close | |
| Profile | Close | Guest state (design shows signed-in "Rahul"); extra rows below the fold: Terms, Privacy, version |
| From Instagram | Close | Lists the next 3 parts (design shows 2) |
| Share | Close | "15s clip" choice only shows for episodes with a clip (demo episode 9 has none); link is `kahani.app/e/<id>` because episode 9 has no app code |
| Dark: Home / Player / Profile | Good | No design for dark mode; tokens give near-black surfaces, light chips, saffron accents. Player is always black |
| Hindi (Home, Ad break, Profile) | Good | No overflow; Devanagari renders with Poppins / Noto Sans Devanagari |

`flutter analyze`: no issues. `flutter test`: all tests pass.
