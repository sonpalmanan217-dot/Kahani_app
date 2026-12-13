# Kahani share-link Worker (Cloudflare)

Serves the share domain (the app's `SHARE_BASE_URL`, e.g. `kahani.app`). A follower who
saw Part 1 on Instagram taps `https://<share domain>/k482` and gets one small page
(poster, title, one button; English + Hindi; no cookies, no analytics, no fonts or scripts
from elsewhere):

| Path | What it does |
|---|---|
| `/k482`, `/K482`, `/code/K482`, `/e/<episodeId>` | landing page for that part (title + poster from the public catalog; a plain page if the catalog is down or the code is unknown) |
| `/` | "get the app" page |
| `/.well-known/assetlinks.json` | Android App Links, from `ANDROID_PACKAGE` + `ANDROID_SHA256` (404 until set) |
| `/.well-known/apple-app-site-association`, `/apple-app-site-association` | iOS Universal Links, from `IOS_APP_ID` (404 until set) |
| `/healthz` | `ok` |
| `/robots.txt` | allows every crawler (see Crawlers) |
| `/app-ads.txt` | the `APP_ADS_TXT` line for AdMob (404 when empty). List this Worker's address as the developer website in both stores. |
| anything else | 404 page, or a redirect to `WEBSITE_URL` when set (must be another host; the same host is ignored) |

The button:

- **Android**: `intent://code/K482#Intent;scheme=kahani;package=<pkg>;S.browser_fallback_url=<Play URL>;end`.
  Opens the app if installed; otherwise Chrome goes to Google Play with
  `&referrer=kahani_code%3DK482` (or `kahani_ep%3D<id>`). The app reads the Play Install
  Referrer once on first open (`app/lib/services/install_handoff.dart`, `InstallReferrer.kt`).
  While `PLAY_LIVE = "false"` (closed test: the Play listing is "item not found" for the
  public) the fallback is the same page (`#soon`), the page says "Coming soon on Google Play",
  and no page shows a Play button. Set `PLAY_LIVE = "true"` the day production is approved.
- **iPhone, `APP_STORE_URL` set**: in the tap, copies the share link itself
  (`https://<share domain>/k482` or `/e/<id>`) to the clipboard, then opens the App Store.
  On first open the app reads it once, opens the part and clears it. (It is a web URL so iOS
  can tell the app "there is a URL" without the paste prompt; the app still accepts the older
  `kahani:K482` marker.) Below it: "Already have the app? Open it" (`kahani://code/K482`).
- **iPhone, no `APP_STORE_URL` yet** (TestFlight, App Review): the main button is
  "Open in the Kahani app" (`kahani://code/K482`, or `kahani://episode/<id>` for `/e/` links)
  plus the code box ("search code K482 in the app"). Never "Coming soon on iPhone".
- **Desktop**: App Store button (when set) first, then Google Play (when `PLAY_LIVE`).

The kicker says "Continue the story you saw on Instagram" only for visitors from Instagram
(its in-app browser user agent, or `?src=ig` on reel/bio links); other shares say
"Someone shared a Kahani story with you". Every page links /privacy, /terms, /support and
/delete-account in the footer.

## Crawlers

`/robots.txt` is `User-agent: * / Allow: /`. Never `Disallow: /`: Google's app-ads.txt
crawler obeys robots.txt (AdMob verification would fail), and the legal pages must be
readable. Share pages and 404s carry `<meta name="robots" content="noindex">` and
`X-Robots-Tag: noindex` instead; the home page (the store "website"/Marketing URL) is
indexable. `/app-ads.txt` is 404 until `APP_ADS_TXT` holds the AdMob line (AdMob > Apps >
View all apps > app-ads.txt), e.g. `google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0`.
After deploying, check `curl -A Google-adstxt https://kahani.tracksync.tech/app-ads.txt`.

## iOS Universal Links (optional; the kahani:// button already covers review)

1. Developer portal: enable **Associated Domains** on App ID `com.kahani.kahani`, then
   regenerate the provisioning profiles (a new entitlement without them fails signing).
2. App: add to `app/ios/Runner/Runner.entitlements`
   `<key>com.apple.developer.associated-domains</key><array><string>applinks:kahani.tracksync.tech</string></array>`.
3. Worker: set `IOS_APP_ID = "<TeamID>.com.kahani.kahani"` in `wrangler.toml`, deploy.
4. Check `https://kahani.tracksync.tech/.well-known/apple-app-site-association` returns 200
   JSON with no redirect (paths `/e/*`, `/code/*`, `/k*`, `/K*`), and Apple's CDN copy:
   `https://app-site-association.cdn-apple.com/a/v1/kahani.tracksync.tech` (can lag a day).
5. On a device with the build installed, tap `https://kahani.tracksync.tech/k482` in Notes:
   the app opens on that part without the page (the app parses https links in
   `lib/state/rules.dart parseLink`).

## Setup

See `docs/LAUNCH_CHECKLIST.md` step 2b. In short:

```sh
cd backend/cloudflare-links
npm install
# edit wrangler.toml: routes (your share domain), CATALOG_URL, ANDROID_PACKAGE,
# APP_STORE_URL (as soon as the App Store Connect record exists), APP_ADS_TXT,
# PLAY_LIVE ("true" once Play production is approved), later ANDROID_SHA256 and IOS_APP_ID
npx wrangler deploy
```

## Tests

```sh
npm test           # vitest in the Workers runtime
npm run typecheck
```
