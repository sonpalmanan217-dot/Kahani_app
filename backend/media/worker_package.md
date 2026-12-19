# Video packaging (raw upload → encrypted HLS on R2)

> **Quick install (Ubuntu/Debian server):** `sudo bash install_packager.sh` — installs ffmpeg,
> pulls the code to `/opt/kahani`, asks for the 3 secrets (hidden), runs a test pass and starts the
> always-on `kahani-packager` service. Re-run it to update the code.

Everything here is Python 3.9+ standard library plus the `ffmpeg` / `ffprobe` tools.

| File | What it does |
|---|---|
| `package_hls.py` | one video → 720p/1080p/480p/360p/240p HLS (capped CRF; 1080p only from a ≥1080x1920 source), AES-128 segments (episodes 2 s, 2 s, then 4 s; Shorts 2 s), fresh key per version, poster, 15 s watermarked share clip, duration; optional upload to R2 |
| `repackage.py` | owner-only: re-package a LIVE episode/Short from its original file (new ladder, new version), verify, upload, switch the row, publish the catalog |
| `package_incoming.py` | queue worker: takes `media_jobs` rows created by the admin panel, packages `incoming/<uuid>.mp4`, updates the episode/short, calls `publish-catalog` |
| `poster_variants.py` | `<hash>_w240.webp` (q70) and `<hash>_w720.webp` (q75) next to every poster under `p/episode/`, `p/short/`, `p/series/` and `p/genre/` (the app loads these, not the original). `--dry-run` lists what is missing; a plain run is the backfill; idempotent. The packager makes them for its own posters, and `package_incoming.py` sweeps every 15 min while idle so admin/Hermes uploads get them too. Needs ffmpeg with libwebp (apt ffmpeg has it), `cwebp` or Pillow |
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

A cron setup must also add the poster variant sweep (the systemd loop runs it on its own
every 15 min while idle; plain `--once` never does), or posters uploaded from the admin panel or
Hermes get no `_w240`/`_w720` variants:
`*/15 * * * * cd /opt/kahani/backend/media && set -a && . ./.env && python3 package_incoming.py --once --sweep-variants >> /var/log/kahani-packager.log 2>&1`

Check which mode prod uses: `systemctl is-active kahani-packager` (systemd) or `crontab -l -u www-data` (cron).
In the systemd loop, a poster whose variants failed on a network/R2 error is retried with backoff
(15 min, 1 h, then every 6 h); only a broken image is left alone until the next restart.

Running two workers is safe (jobs are claimed atomically). A 2-minute 1080x1920 episode takes
roughly 4–8 minutes on a 2-vCPU server (x264 `medium`, 5 renditions; about 2x the old
4-rendition ladder because the 1080p rung has more pixels than the other four together).
A 720x1280 source skips 1080p and costs about what it did before.

## Manual usage (owner only)

```sh
python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --verify          # local only, proves decryption
python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --upload          # + upload to R2
python3 ../hermes/publish_episode.py --meta ep.json --video ep.mp4 --approve
```

`--verify` decodes every rendition end to end with the key (ffprobe/ffmpeg) and checks that
a raw segment is unreadable without it.

### Re-package a live episode (e.g. to add the 1080p rung)

Versions packaged before the 1080p rung keep their old ladder, and the raw uploads were
deleted after packaging, so use your own original file (the 1080x1920 export, not a
download from the app). On the packaging server or the owner's machine, with the `.env` loaded:

```sh
python3 repackage.py original-ep1.mp4 --id <episode id> --dry-run     # local: which rungs, decrypt check
python3 repackage.py original-ep1.mp4 --id <episode id> --no-catalog  # upload + switch the row
python3 repackage.py original-ep6.mp4 --id <episode id>               # the last one also publishes the catalog
python3 repackage.py short.mp4 --id sh-x --kind short
```

It refuses a file whose length differs from the row's `duration_sec` by more than 2 s / 5 %
(`--force-duration` to override), packages a NEW `<ver>` with a fresh key, verifies it,
uploads it and only then sets `media_path` / `media_ver`, and only if `media_ver` is still
the one it read (an admin upload in the meantime wins). Status, access, `duration_sec`,
`poster_url` and `clip_url` are kept (`--new-poster`, `--new-clip --clip-start 12` replace
them). The old version stays in R2 so phones mid-play finish normally; delete
`v/<id>/<old ver>/` and `k/<id>/<old ver>/` later if you want the space back.

## Output layout (R2)

```
v/<episodeId>/<ver>/master.m3u8
v/<episodeId>/<ver>/720p/index.m3u8   seg_00001.ts …     (720x1280,  CRF 22, peak 2.0 Mbps + AAC 128k; listed first)
v/<episodeId>/<ver>/1080p/…                               (1080x1920, CRF 21, peak 4.0 Mbps + AAC 128k; source ≥1080x1920 only)
v/<episodeId>/<ver>/480p/…                                (480x854,   CRF 23, peak 0.9 Mbps + AAC 96k)
v/<episodeId>/<ver>/360p/…                                (360x640,   CRF 24, peak 0.5 Mbps + AAC 64k)
v/<episodeId>/<ver>/240p/…                                (240x426,   CRF 26, peak 0.28 Mbps + AAC 48k)
k/<episodeId>/<ver>/key.bin                               (16 bytes, served only with a token)
s/<shortId>/<ver>/…   k/<shortId>/<ver>/key.bin           (Shorts, same layout)
p/episode/<id>/<hash>.webp|.jpg   p/short/<id>/<hash>.…   (poster; .jpg when ffmpeg lacks libwebp)
p/clip/<episodeId>/<hash>.mp4                             (15 s share clip, watermarked)
```

### Why this ladder (sharp on good networks, still plays on weak 4G)

- **1080p rung** (CRF 21, capped at 4 Mbps; `BANDWIDTH` in the master can reach ~7-8 Mbps because a 2 s segment may burst to ~2x the cap) for good
  4G/5G/Wi-Fi: captions, the `@handle` and the thin border stay crisp. Made only when the
  source is at least 1080x1920 (as displayed, phone rotation included): never upscaled,
  since an upscaled rung costs 2x the bytes for no extra detail.
- **720p listed first** in `master.m3u8`: iPhones (AVPlayer) start on the first entry, then
  adapt. 480p first meant a soft first few seconds on every iPhone; 1080p first would make the
  first 2 s segment up to ~1.9 MB. 720p uses a 1x VBV buffer, so its first segment is at most ~0.75 MB at its 2 Mbps cap
  (illustrated art is usually far below), about 0.5–1 s on 5–10 Mbps 4G. Android (ExoPlayer)
  starts from its bandwidth estimate (the master has `CODECS`, so no probe chunk), not the order.
- **480p/360p/240p rungs**: below ~2 Mbps the player steps down instead of stalling.
- **Lanczos downscaling** for every rung (sharper small text than the default bicubic).
- **Capped CRF** (`-crf` + `-maxrate`/`-bufsize`, no fixed `-b:v`): quiet talking scenes use
  far fewer bits; the cap keeps `BANDWIDTH` honest for switching.
- **Short start segments**: keyframes are forced at 0, 2, 4, 8, 12… s in every rendition, so
  episodes start with two 2 s segments and the rungs stay aligned. Shorts use 2 s throughout.
- Offline downloads still take 480p (the app picks the best rung ≤ 480 short side).
- Encoding uses x264 `-preset medium` (slower, ~15-20% smaller) for every rung. With 1080p a
  2-minute episode takes about twice the CPU it did with the old 4-rung ladder (measured; a
  faster preset on 1080p alone saved only ~3%); set `KAHANI_X264_PRESET=veryfast` for a quick run.

Changing the ladder only affects newly packaged versions; re-package an old episode with
`repackage.py` to give it the new rungs (the app plays both).

The playlists reference the key as `/k/<id>/<ver>/key.bin`; the Worker appends the viewer's
token to that URI and to every segment when it serves the playlist.

## Tests

```sh
python3 -m unittest discover -s backend/media/tests -v
```

Covers SigV4 against AWS's published test vectors, R2 round trips against a local fake S3
that re-verifies signatures, real ffmpeg packaging + decryption checks, the queue worker
(success, failure, bad keys), the ladder (1080p made for a 1080x1920 source, skipped for a
720x1280 one), `repackage.py` against a live row, and `publish_episode.py --video` end to end.
