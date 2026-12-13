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
| `/app-ads.txt` | the `APP_ADS_TXT` line for AdMob (404 when empty). List this Worker's address as the developer website in both stores. |
| anything else | 404 page, or a redirect to `WEBSITE_URL` when set (must be another host; the same host is ignored) |

The button:

- **Android**: `intent://code/K482#Intent;scheme=kahani;package=<pkg>;S.browser_fallback_url=<Play URL>;end`.
  Opens the app if installed; otherwise Chrome goes to Google Play with
  `&referrer=kahani_code%3DK482` (or `kahani_ep%3D<id>`). The app reads the Play Install
  Referrer once on first open (`app/lib/services/install_handoff.dart`, `InstallReferrer.kt`).
- **iPhone**: in the tap, copies `kahani:K482` (or `kahani:e/<id>`) to the clipboard, then opens
  `APP_STORE_URL`. On first open the app reads the clipboard only if it holds text, opens the
  part if it is our marker, and clears it.

## Setup

See `docs/LAUNCH_CHECKLIST.md` step 2b. In short:

```sh
cd backend/cloudflare-links
npm install
# edit wrangler.toml: routes (your share domain), CATALOG_URL, ANDROID_PACKAGE,
# APP_STORE_URL, later ANDROID_SHA256 and IOS_APP_ID
npx wrangler deploy
```

## Tests

```sh
npm test           # vitest in the Workers runtime
npm run typecheck
```
