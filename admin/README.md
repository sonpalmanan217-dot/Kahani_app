# Kahani Admin

> **Free launch update, 15 December 2026.** Use non-exclusive series and choose Free for every part, including parts 3 and later. Ignore historical gifts and ad analytics for this launch. See the [current release checklist](../docs/store/independent-audit/owner-checklist.md) and follow it for this release.

The web panel for managing Kahani content: genres, series, episodes, shorts, the
Hermes review queue, video uploads to Cloudflare R2, the published catalog, and
complimentary Premium for viewers.

It is a static site (Vite + React + TypeScript + supabase-js + hls.js), so it can
be hosted for free on **Cloudflare Pages**. It talks to:

| What | Used for |
|---|---|
| Supabase (Auth + tables) | sign-in, admin check, all content tables, `media_jobs`, `profiles`, `entitlements`, `admins`, `catalog_publish_log` |
| Edge Function `r2-upload-url` | presigned PUT URLs for raw videos (`incoming/…`) and posters (`p/…`) |
| Edge Function `video-token` | short-lived token URL for the preview player |
| Edge Function `publish-catalog` | the "Publish catalog" button |
| Cloudflare Worker (`VITE_MEDIA_BASE_URL`) | poster URLs, preview playback, "Test media Worker" in Settings |

Screenshots (demo data): [`screenshots/`](screenshots/).

---

## 1. Run it on your computer

You need Node.js 20 or newer.

```bash
cd admin
npm install
cp .env.example .env.local      # then open .env.local and fill in the values
npm run dev                     # opens http://localhost:5173
```

`.env.local` values (all are **public** browser values — never put a Supabase
secret key (`sb_secret_…`), the legacy service_role key, R2 keys or
`MEDIA_TOKEN_SECRET` here):

| Variable | Where to find it |
|---|---|
| `VITE_SUPABASE_URL` | Supabase › Project Settings › API › Project URL |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | Supabase › Project Settings › API Keys › **Publishable key** (`sb_publishable_…`). The old `VITE_SUPABASE_ANON_KEY` is still read when this is empty, but the legacy anon key stops working when Supabase retires legacy keys (2027). Settings flags a secret / service_role key as "Wrong key". |
| `VITE_MEDIA_BASE_URL` | Your Worker's custom domain, e.g. `https://media.yourdomain.com` (no trailing slash) |
| `VITE_FUNCTIONS_URL` | Optional. Leave empty to use `<Supabase URL>/functions/v1` |

If a value is missing the login page says exactly which one, and Settings shows
the status of each.

### Try it without Supabase (demo mode)

```bash
npm run demo        # same as VITE_DEMO=1 npm run dev
```

Demo mode fills the panel with fake, in-memory data (resets on reload). Any email
and password signs in. Uploads, packaging jobs and publishing are simulated.
Never deploy a demo build for real use.

### Checks

```bash
npm run lint     # ESLint, zero warnings allowed
npm test         # Vitest unit tests (K-code, IST dates, validation, env, premium)
npm run build    # type-check + production build into dist/
```

To refresh the screenshots: start `npm run demo -- --port 5199`, then
`PLAYWRIGHT_DIR=<path to node_modules/playwright> npm run screenshots`.

---

## 2. Before the first sign-in (one time)

1. Run `backend/supabase/schema.sql` (v4) in Supabase › SQL Editor. It creates the
   `admins`, `media_jobs`, `entitlements`, `profiles` and `catalog_publish_log`
   tables and the admin write policies.
2. Create your account: Supabase › Authentication › Users › **Add user** (email +
   password). Copy its **User UID**.
3. Make yourself the owner — Supabase › SQL Editor:
   ```sql
   insert into public.admins (user_id, role) values ('PASTE-YOUR-USER-UID', 'owner');
   ```
4. Allow the panel to upload straight to R2: Cloudflare › R2 › `kahani-media` ›
   Settings › **CORS policy**:
   ```json
   [
     {
       "AllowedOrigins": ["https://admin.yourdomain.com", "http://localhost:5173"],
       "AllowedMethods": ["PUT"],
       "AllowedHeaders": ["content-type"],
       "MaxAgeSeconds": 3600
     }
   ]
   ```
5. In Supabase › Authentication › URL Configuration, add your admin URL to
   **Redirect URLs** (needed for the "Email link" sign-in).

Adding editors later: invite them in Supabase › Authentication › Users › Invite,
then paste their UID in the panel under **Settings › Admins** (owner only).

---

## 3. Deploy to Cloudflare Pages

**Option A — connect the Git repository (recommended):**

1. Cloudflare dashboard › Workers & Pages › **Create** › Pages › Connect to Git.
2. Pick the repository, then set:
   - Framework preset: **Vite** (or None)
   - Root directory: `admin`
   - Build command: `npm run build`
   - Build output directory: `dist`
3. Settings › Environment variables (Production): add `VITE_SUPABASE_URL`,
   `VITE_SUPABASE_PUBLISHABLE_KEY`, `VITE_MEDIA_BASE_URL` (and `VITE_FUNCTIONS_URL` if you
   use a custom one). Also `NODE_VERSION` = `20`.
4. Save and deploy. Every push redeploys automatically.
5. Custom domain: the Pages project › Custom domains › add `admin.yourdomain.com`.
6. Recommended: Cloudflare Zero Trust › Access › protect `admin.yourdomain.com`
   with an email allow-list, so only your team can even load the page.

**Option B — upload from your computer:**

```bash
cd admin
npm run build                                   # uses .env.local values
npx wrangler pages deploy dist --project-name kahani-admin
```

`public/_redirects` makes deep links like `/episodes/abc` work, and
`public/_headers` adds security headers and `noindex`.

Note: `VITE_*` values are baked in at build time. After changing them in
Cloudflare, trigger a new deployment.

---

## How things work

- **Sign-in**: Supabase Auth (password or email link). After sign-in the panel
  reads the user's row in `admins`; anyone not listed is signed out again with a
  clear message. All writes are also enforced by Row Level Security (`is_admin()`).
- **Times**: every date/time field is typed and shown in India Standard Time
  (UTC+05:30) whatever the computer's timezone; the database stores UTC.
- **App codes**: "Suggest next" picks one above the highest code in use (min
  K100); the field checks uniqueness live and again on save.
- **Episode order**: drag rows on a series page, then "Save numbering". The panel
  renumbers in two passes so the unique `(series_id, episode_number)` never clashes.
- **Video upload**: the browser asks `r2-upload-url` for a presigned URL, PUTs the
  file directly to R2 (`incoming/<uuid>.mp4`) with a progress bar, then inserts a
  `media_jobs` row (`status = 'queued'`). The packager
  (`backend/media/package_incoming.py`) turns it into encrypted HLS and sets
  `media_path` / `media_ver`. The panel polls the job every 4 s.
- **Preview**: the player asks `video-token` for a 4-hour URL and plays it with
  hls.js (Safari plays HLS natively).
- **Publish catalog**: calls `publish-catalog`, which writes `catalog/v1.json` to
  R2. Phones read that snapshot, so publish after approving or editing content.
- **Premium gifts**: Users › find by phone › Grant Premium writes
  `entitlements(premium_until, source = 'admin')`. Paid subscriptions keep
  coming from the RevenueCat webhook.

## Folder map

```
src/
  api/          types.ts (row shapes + Api interface), supabaseApi.ts (live),
                demoApi.ts + demoData.ts (VITE_DEMO=1), errors.ts (friendly messages)
  auth/         session + admin check
  components/   Layout (sidebar, Publish button), Upload (R2 PUT with progress),
                MediaPanel (jobs + polling), HlsPlayer, ui.tsx, Modal, Toast
  lib/          ist.ts, kcode.ts, validation.ts, format.ts, reorder.ts, env.ts,
                premium.ts (+ *.test.ts)
  pages/        Login, Dashboard, Review, Series*, Episode*, Short*, Genres, Users, Settings
```
