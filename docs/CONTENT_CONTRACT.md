# Content contract: how Hermes publishes to the app

The app shows whatever is in two Supabase tables, `series` and `episodes`.
Each episode is one full story **video**. Hermes adds one row per finished
video with `backend/hermes/publish_episode.py`.

## Flow

1. Hermes makes the full story video (as now) and a poster image.
2. Hermes cuts the reel for Instagram (as now).
3. **New:** Hermes runs one of these:
   - `python3 publish_episode.py --meta episode.json --video story.mp4 --poster poster.jpg`
     uploads both to the public `media` bucket in Supabase.
   - `python3 publish_episode.py --meta episode.json --video-url https://<your-video-cdn>/story.mp4 --poster poster.jpg`
     when the video is already on a video CDN (recommended once you have many viewers).

   Either way the row lands with `status = pending_review`.
4. You approve: set `status` to `published` in Supabase Table Editor, or
   `python3 publish_episode.py --approve-id <id>`. Add `--approve` in step 3 to skip review.
5. The app shows it from `publish_at`. Anyone can unlock it up to 24 hours early
   with a rewarded ad.

## Episode fields (`episode.json`)

| Field | Required | Example | Notes |
|---|---|---|---|
| `id` | yes | `ramayan-05` | lowercase, digits, `-` or `_`. Permanent: used in share links. Same id again = update. |
| `page` | yes | `katha_untold` | `katha_untold` or `ansuni_kathayein` (which shelf). |
| `title` | yes | `हनुमान और सुरसा` | Hindi title shown on the video. |
| `title_latin` | no | `Hanuman aur Sursa` | Hinglish spelling, used by search. Strongly recommended. |
| `series_id` | no | `ramayan` | Must exist in `series`. Leave out for a one-off story. |
| `episode_number` | if series | `5` | Order inside the series. |
| `summary` | no | `समुद्र पार…` | One line under the title. |
| `duration_sec` | yes | `420` | Length of the full video, shown on cards before it loads. |
| `aspect_ratio` | no | `0.5625` | width / height. `0.5625` = 9:16 reel (default), `1.7778` = 16:9 (gets a full-screen landscape button). |
| `tags` | no | `["hanuman","sundarkand"]` | Extra search words (Hinglish). |
| `publish_at` | no | `2026-12-06T06:00:00+05:30` | When it goes live. Default: now. Schedule the daily story here. |
| `premium_only` | no | `false` | Ignored while Premium is switched off (launch). |

Set by the script, not by you: `video_url`, `poster_url`, `status`, `source`.

## Files

- **Video:** mp4, H.264 video + AAC audio, 9:16 (1080 x 1920 or 720 x 1280), "fast start"
  (moov atom at the front) so it starts playing before it fully downloads.
  With ffmpeg: `ffmpeg -i in.mp4 -c:v libx264 -crf 23 -preset medium -c:a aac -b:a 128k -movflags +faststart story.mp4`.
  HLS (`.m3u8`) also plays, but can't be saved for offline viewing.
- **Poster:** jpg or webp, same shape as the video (1080 x 1920 for 9:16). Shown on every card
  and while the video loads, so pick a strong frame with the main character.

## Series

Add new series once, in Supabase Table Editor > `series`
(`id`, `page`, `title`, `title_latin`, `description`, `poster_url`, `sort_order`).

## What the app reads

`GET {SUPABASE_URL}/rest/v1/series?select=*&order=sort_order.asc` and
`GET {SUPABASE_URL}/rest/v1/episodes?select=*&status=eq.published&publish_at=lte.<now+24h>`
with the public anon key. Row level security only allows reading published rows,
so the anon key in the app cannot change anything.

## Keys

- `SUPABASE_SERVICE_ROLE_KEY`: full access. Only on the Hermes server, as an environment variable.
- `SUPABASE_ANON_KEY`: read-only. Goes into the app build.
