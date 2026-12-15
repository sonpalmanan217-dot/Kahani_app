# Hermes: let your AI agents run Kahani

## Live addresses (production)

| What | Address |
|---|---|
| Hermes agent API (JSON + MCP) | `https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/hermes` |
| Admin panel (owner: keys, review, publish) | `https://kahani-admin.tracksync.tech` |
| Media / catalog | `https://kahani-media.tracksync.tech` (catalog: `/catalog/v1.json`) |
| Share links + legal pages | `https://kahani.tracksync.tech` (e.g. `/k482`, `/privacy`) |

`kahani.app` is **not** ours (parked domain) — never use it.

Hermes agents can work on Kahani for you through one web address (the `hermes`
Edge Function). Each agent gets its **own key** with only the permissions you choose.
You can switch a key off at any time.

## What Hermes can do

There are 41 actions ("tools"). An agent only sees the ones its key allows.

- **Read the library**: dashboard totals, genres, series, episodes, shorts, upload jobs,
  free K-codes for Instagram, a dry run of the catalog.
- **Prepare new content**: create episodes and shorts as drafts, fix drafts, upload
  videos and posters from the agent's computer.
- **Run the admin side** (only if you allow it): approve or reject drafts, edit live
  content, reorder genres and episodes, publish the catalog, delete content, read
  analytics, look up viewers, gift Premium, add or remove editors.

There is no "run any SQL" or "call any URL" tool. Every action is checked, and
mistakes such as an unknown field, a too-long title or a stale edit are refused.

### The review rule

Anything an agent creates **waits for a human**. New episodes and shorts start as
**Pending review** and are not in the app until someone approves them in
**Admin › Review queue**. A writer key can only change drafts that are still pending
review. It cannot touch live content.

Only a key with **Review and edit live content** (`review.write`) can approve,
edit live items or replace a live video. Give that to an agent only if you are happy
for it to put things in the app without you.

## 1. Create a key

You must be an **owner** in the admin panel.

1. Open the admin panel › **Settings** › **Hermes agents** › **Create key**.
2. Name it after the agent and its job, e.g. `Hermes – video uploads`.
3. Pick the permissions (see the table below). The safe default is already ticked.
4. Pick how long it lasts (1 to 365 days; 90 is the default).
5. Click **Create key**. Copy the key **now** (it starts with `kh_`). It is shown
   only once. Kahani stores only a fingerprint of it.
6. Click **Test connection**. "Connected" means the function is deployed and the key works.
7. Put the key in a password manager and in the agent's private `.env` file
   (step 2). Never paste it into a chat, a prompt, a screenshot or Git.

One agent = one key. If an agent is replaced or a key may have leaked, revoke it
and make a new one.

## Which permissions to give

**Recommended for a video agent: the default writer set**
(`catalog.read` + `drafts.write` + `media.upload`). It can read the library, create
drafts and upload videos, and everything waits for your approval. It sees 20 tools.

| Permission | What it allows |
|---|---|
| `catalog.read` (Read catalog) | Read genres, series, episodes, shorts, jobs and dashboard totals. **Default.** |
| `drafts.write` (Prepare drafts) | Create episodes and shorts as drafts, edit its pending drafts. **Default.** |
| `media.upload` (Upload media) | Upload videos and posters for packaging. **Default.** |
| `media.preview` (Preview video) | Get a 15-minute private link to watch any video, including Premium and unreleased ones. |
| `catalog.edit` (Manage genres and series) | Create and change genres and series and their order. These can go live at the next catalog refresh. |
| `review.write` (Review and edit live content) | Approve or reject drafts, edit live items, renumber episodes and (with `media.upload`) replace live videos. **Skips your review.** Give it only to agents a person supervises: a human should approve Mythology and Devotional episodes before they go live. |
| `catalog.publish` (Publish catalog) | Refresh the app's catalog right away. |
| `content.delete` (Delete content) | Permanently delete items, including a whole series with its episodes. |
| `analytics.read` (View analytics) | Read the aggregate reports from Admin › Analytics. |
| `users.read` (Find viewers) | Look up a viewer by phone number or user ID and see Premium status. Personal data. Viewer-chosen names are not returned. |
| `premium.write` (Manage Premium gifts) | Give or end free Premium. A paid store subscription always keeps running until its store expiry. |
| `team.manage` (Manage editors) | Add or remove editors. Only accounts with a confirmed e-mail (never an app viewer's anonymous ID). Cannot add or remove owners. An editor can do almost everything in the admin panel, so prefer adding people yourself. |

Give the last six only when an agent truly needs them, and give each to a separate,
short-lived key if you can.

## 2. Connect Hermes (MCP)

The endpoint is:

```
https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/hermes
```

`tewhdppsxegceqlamoqt` is the id in your Supabase URL (Supabase › Project Settings › API).
It speaks MCP over **streamable HTTP** and also plain JSON (step 3).

1. On the Hermes computer, add the key to `~/.hermes/.env` (a private file):
   ```sh
   KAHANI_AGENT_KEY=kh_paste_your_key_here
   KAHANI_API_URL=https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/hermes
   ```
2. Add this to `~/.hermes/config.yaml` (the same text is in Admin › Settings ›
   Hermes agents › "Connect Hermes with MCP"). The key itself stays in `.env`:
   ```yaml
   mcp_servers:
     kahani:
       url: "https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/hermes"
       headers:
         Authorization: "Bearer ${KAHANI_AGENT_KEY}"
   ```
3. Check it: `hermes mcp test kahani`. It should say **Connected** and list the tools
   (20 for a writer key).
4. Give the agent `docs/VIDEO_BOT_BRIEF.md` as its instructions.

Other MCP clients use the same two things: the URL above as a **streamable HTTP**
server, and the header `Authorization: Bearer <key>`. No session or login is needed.

## 3. Plain JSON (curl)

Every tool can also be called with a simple POST: `{"action": "<tool>", "input": {...}}`.

```sh
export KAHANI_API_URL=https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/hermes
export KAHANI_AGENT_KEY=kh_...   # better: load it from the private .env file

# Who am I and what can I do?
curl -s "$KAHANI_API_URL" -H "Authorization: Bearer $KAHANI_AGENT_KEY" \
  -H "Content-Type: application/json" -d '{"action":"describe"}'

# Create a draft episode (it waits for review)
curl -s "$KAHANI_API_URL" -H "Authorization: Bearer $KAHANI_AGENT_KEY" \
  -H "Content-Type: application/json" -d '{
    "action": "create_episode",
    "input": {"id": "mahabharat-untold-02", "series_id": "mahabharat-untold",
              "episode_number": 2, "title": "शकुनि का पासा", "title_en": "The Dice"}
  }'
```

Answers look like `{"ok": true, "data": ...}` or `{"error": "...", "detail": "..."}`.
Common errors: `unauthorized` (wrong, expired or revoked key), `forbidden` (the key
lacks that permission), `invalid_input`, `duplicate` (ID, episode number or K-code
already used), `conflict` (someone changed it first: read it again), `rate_limited`
(about 120 requests a minute per key; wait a minute). A request body is limited to
128 KB, so files always go through `request_upload`.

## 4. Upload a video from the agent's computer (kahani.py)

`kahani.py` (Python 3.9+, nothing to install) sends the file **straight to storage**
with a short-lived signed link. The agent never needs the database or storage passwords.

1. Copy `backend/hermes/kahani.py` to the Hermes computer. Set `KAHANI_API_URL` and
   `KAHANI_AGENT_KEY` (step 2).
2. Write the episode details in a JSON file, like `example_episode.json` in this folder.
3. Create the draft and upload the video (and an optional poster) in one go:
   ```sh
   python3 kahani.py submit --kind episode --meta episode.json --video ep.mp4 --poster poster.jpg
   ```
   For a short use `--kind short` (see `example_short.json`).
4. To add or replace the video of an existing draft:
   ```sh
   python3 kahani.py upload --kind episode --id mahabharat-untold-02 --video ep.mp4
   ```
5. The packaging server turns the video into protected streams. Check progress:
   ```sh
   python3 kahani.py list_media_jobs --json '{"target_id": "mahabharat-untold-02"}'
   ```
   `done` means it is ready for review. Any tool works the same way:
   `python3 kahani.py describe`, `python3 kahani.py check_app_code`.
6. You (or a key with `review.write`) approve it in **Admin › Review queue**. It appears in the
   app after its `publish_at` time and the next catalog refresh (about a minute).

`publish_episode.py` is an **owner-only** script. It needs the Supabase secret key (`SUPABASE_SECRET_KEY`, `sb_secret_…`) and
R2 keys, which skip every agent permission, the review queue and revocation. Never put those
keys, or the packaging server (`backend/media`), on the computer where an agent runs. The agent
needs only `KAHANI_API_URL` and `KAHANI_AGENT_KEY`.

Upload limits for agent keys: one open upload per item, 3 open uploads and 10 unfinished jobs per
key, links valid for 2 hours, videos up to 2 GB (`HERMES_MAX_UPLOAD_MB`). The packager also refuses
files over `PACKAGER_MAX_INPUT_MB` (4096) or `PACKAGER_MAX_INPUT_SEC` (900) and deletes them.

## 5. Revoke a key

1. Admin › **Settings** › **Hermes agents**.
2. Click **Revoke** next to the key. It stops working on the next request.

Keys also stop working when they expire, or if the owner who made them is no longer an
owner. The list shows each key's last action and time, so you can spot a key that
should not be in use.

## Setup and tests (for developers)

- Deploy: see `docs/LAUNCH_CHECKLIST.md` › step 8b.
- Unit tests: `backend/supabase/functions/run_tests.sh` (`tests/hermes_test.ts`).
- SQL tests: `backend/supabase/tests/run_sql_tests.sh` (`05_hermes.sql`).
- Full end-to-end run on a private local stack: [`e2e/README.md`](e2e/README.md).

## Free launch content

Use a non-exclusive series and explicitly send `"access": "free"` with every episode, including part 3 and later. The updated local writer defaults to free. An older deployed writer may still assign an ad requirement. Check the saved draft before requesting approval.

Hermes refuses `access` other than `free`, `exclusive: true` on a series, and episodes or Shorts in an exclusive series. Approving (`review_content`, the admin panel and `publish_episode.py --approve` / `--approve-id`) refuses an episode that is not free or belongs to an exclusive series, and a Short of an exclusive series or linked to such an episode. The public catalog and share pages list only free parts of non-exclusive series.

A Short should reference a released free episode in its own series. Review historical drafts individually. Content rights must allow free playback before you change any access setting. Restricted stories and Premium grants have no viewer-facing role in this release.
