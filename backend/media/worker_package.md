# Video packaging (raw upload → encrypted HLS on R2)

> **Quick install (Ubuntu/Debian server):** `sudo bash install_packager.sh` — installs ffmpeg,
> pulls the code to `/opt/kahani`, asks for the 3 secrets (hidden), runs a test pass and starts the
> always-on `kahani-packager` service. Re-run it to update the code.

Everything here is Python 3.9+ standard library plus the `ffmpeg` / `ffprobe` tools.

| File | What it does |
|---|---|
| `package_hls.py` | one video → 480p/720p/360p/240p HLS (capped CRF), AES-128 segments (episodes 2 s, 2 s, then 4 s; Shorts 2 s), fresh key per version, poster, 15 s watermarked share clip, duration; optional upload to R2 |
| `package_incoming.py` | queue worker: takes `media_jobs` rows created by the admin panel, packages `incoming/<uuid>.mp4`, updates the episode/short, calls `publish-catalog` |
| `r2.py` | tiny S3/R2 client (SigV4 signing, put/get/list/delete/presign) |
| `supabase_rest.py` | tiny Supabase REST + Edge Function client (Supabase secret key `sb_secret_…` in the `apikey` header; legacy service_role key as a fallback) |
| `../hermes/publish_episode.py` | Owner-only (needs the Supabase secret key and R2 keys): `--video ep.mp4` packages + uploads + updates the row + publishes the catalog. Agents use `kahani.py` |

## How an admin upload becomes playable

1. Admin panel asks `r2-upload-url` for a presigned PUT and uploads the raw file to `incoming/<uuid>.mp4`.
2. Admin panel inserts `media_jobs(kind, target_id, incoming_key, status='queued')`.
3. `package_incoming.py` (running on any machine with ffmpeg, not the one where AI agents run) claims the job
   with the `claim_media_job()` RPC (`queued → processing`, atomic; sets `started_at`, `attempts`, `worker`), downloads the file, packages it, uploads
   `v|s/<id>/<ver>/…` + `k/<id>/<ver>/key.bin` + poster/clip under `p/…` (playlists last),
   writes `media_path`, `media_ver`, `duration_sec` (and `poster_url` / `clip_url` if they were empty)
   on the row, marks the job `done` (or `failed` with the error), deletes the raw upload and calls
   `publish-catalog`.
4. The admin panel shows the job status; the app plays the new version via `video-token`.

Job statuses: `uploading` → `queued` → `processing` → `done` | `failed` (or `cancelled`).
To retry a failed job, set its status back to `queued` in the Table Editor. If a worker is
killed mid-job, the next poll of any worker re-queues the row after 1 hour in `processing`
(and marks it `failed` after 3 attempts), so nothing stays stuck; the admin panel also stops
treating it as active after an hour.

## Install on the packaging server (Ubuntu/Debian)

This machine holds the Supabase secret key and R2 keys. Do not run AI agents on it: they get a `kh_` key
and `backend/hermes/kahani.py` instead (`backend/hermes/README.md`).

```sh
sudo apt update && sudo apt install -y ffmpeg python3
cd /opt && sudo git clone <your repo> kahani      # or copy the backend/ folder
cd /opt/kahani/backend/media
cp .env.example .env && nano .env                  # fill in the values (see comments)
set -a; . ./.env; set +a
python3 package_incoming.py --once                 # test: processes one queued job (or says none)
```

Run it forever with systemd — `/etc/systemd/system/kahani-packager.service`:

```ini
[Unit]
Description=Kahani video packaging worker
After=network-online.target

[Service]
WorkingDirectory=/opt/kahani/backend/media
EnvironmentFile=/opt/kahani/backend/media/.env
ExecStart=/usr/bin/python3 package_incoming.py --interval 15
Restart=always
RestartSec=10
User=www-data
Nice=10

[Install]
WantedBy=multi-user.target
```

```sh
sudo systemctl daemon-reload && sudo systemctl enable --now kahani-packager
journalctl -u kahani-packager -f                  # one JSON line per event
```

Or with cron (every minute, one job per run): `* * * * * cd /opt/kahani/backend/media && set -a && . ./.env && python3 package_incoming.py --once >> /var/log/kahani-packager.log 2>&1`

Running two workers is safe (jobs are claimed atomically). A 2-minute 1080p episode takes
roughly 2–4 minutes of CPU on a 2-vCPU server (x264 `medium`, 4 renditions).

## Manual usage (owner only)

```sh
python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --verify          # local only, proves decryption
python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --upload          # + upload to R2
python3 ../hermes/publish_episode.py --meta ep.json --video ep.mp4 --approve
```

`--verify` decodes every rendition end to end with the key (ffprobe/ffmpeg) and checks that
a raw segment is unreadable without it.

## Output layout (R2)

```
v/<episodeId>/<ver>/master.m3u8
v/<episodeId>/<ver>/480p/index.m3u8   seg_00001.ts …     (480x854,  peak 0.9 Mbps + AAC 96k; listed first)
v/<episodeId>/<ver>/720p/…                                (720x1280, peak 1.6 Mbps + AAC 96k)
v/<episodeId>/<ver>/360p/…                                (360x640,  peak 0.5 Mbps + AAC 64k)
v/<episodeId>/<ver>/240p/…                                (240x426,  peak 0.28 Mbps + AAC 48k)
k/<episodeId>/<ver>/key.bin                               (16 bytes, served only with a token)
s/<shortId>/<ver>/…   k/<shortId>/<ver>/key.bin           (Shorts, same layout)
p/episode/<id>/<hash>.webp|.jpg   p/short/<id>/<hash>.…   (poster; .jpg when ffmpeg lacks libwebp)
p/clip/<episodeId>/<hash>.mp4                             (15 s share clip, watermarked)
```

### Why this ladder (weak 4G, low-end Android)

- **240p/360p rungs**: below ~1 Mbps the player steps down instead of stalling.
- **480p listed first** in `master.m3u8`: iPhones start on the first entry (a ~0.25 MB
  first segment instead of ~0.9 MB at 720p). Android picks by measured bandwidth anyway.
- **Capped CRF** (`-crf` + `-maxrate`/`-bufsize`, no fixed `-b:v`): quiet talking scenes use
  far fewer bits; the cap keeps `BANDWIDTH` honest for switching.
- **Short start segments**: keyframes are forced at 0, 2, 4, 8, 12… s in every rendition, so
  episodes start with two 2 s segments and the rungs stay aligned. Shorts use 2 s throughout.
- Offline downloads still take 480p (the app picks the best rung ≤ 480 short side).
- Encoding uses x264 `-preset medium` (slower, ~15-20% smaller). A 2-minute episode takes a few
  minutes of CPU on 2 vCPUs; set `KAHANI_X264_PRESET=veryfast` for a quick run.

Changing the ladder only affects newly packaged versions; re-package an old episode to give it
the new rungs (the app plays both).

The playlists reference the key as `/k/<id>/<ver>/key.bin`; the Worker appends the viewer's
token to that URI and to every segment when it serves the playlist.

## Tests

```sh
python3 -m unittest discover -s backend/media/tests -v
```

Covers SigV4 against AWS's published test vectors, R2 round trips against a local fake S3
that re-verifies signatures, real ffmpeg packaging + decryption checks, the queue worker
(success, failure, bad keys) and `publish_episode.py --video` end to end.
