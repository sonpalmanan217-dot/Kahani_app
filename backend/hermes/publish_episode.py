#!/usr/bin/env python3
"""OWNER-ONLY: publish one Kahani episode (or Shorts clip) with full server credentials.

Do NOT install this or its keys where an AI agent runs. It uses the Supabase secret key and
R2 keys, so it bypasses agent permissions, review, rate limits and revocation. Agents use
kahani.py with a scoped kh_ key instead (see README.md and docs/VIDEO_BOT_BRIEF.md).

--video file.mp4 (recommended): packages the video into ENCRYPTED HLS
(480p/720p/360p/240p, AES-128, 2 s then 4 s segments) with ../media/package_hls.py, uploads it
to the private Cloudflare R2 bucket, writes media_path / media_ver on the row
and then calls the `publish-catalog` Edge Function. A poster and a 15 s
watermarked share clip are generated automatically unless you pass your own.

--video-url URL (legacy/demo): stores a public video URL as-is (no upload).

Python 3.9+, standard library only (+ ffmpeg for --video).

Environment (owner's own machine or the packaging server only; never in the app or on an agent's machine):
  SUPABASE_URL               e.g. https://abcd.supabase.co
  SUPABASE_SECRET_KEY        sb_secret_... : Supabase > Project Settings > API Keys > Secret keys
                             (legacy fallback: SUPABASE_SERVICE_ROLE_KEY, the old service_role JWT)
  For --video (R2):
  R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET (default kahani-media)
  MEDIA_BASE_URL             e.g. https://media.example.com (the Worker's domain)

Usage:
  python3 publish_episode.py --meta episode.json --video ep.mp4 [--poster poster.jpg] [--clip clip15s.mp4] [--approve]
  python3 publish_episode.py --meta episode.json --video-url https://cdn.example.com/ep.mp4 --poster poster.jpg
  python3 publish_episode.py --short --meta short.json --video clip.mp4 [--approve]
  python3 publish_episode.py --meta episode.json --check          # validate only
  python3 publish_episode.py --approve-id mahabharat-untold-09     # publish a reviewed row
  python3 publish_episode.py --short --approve-id sh-karna
  Add --no-catalog to skip calling publish-catalog (e.g. when batch-uploading; publish once at the end).

Safety rules:
  * Without --approve a NEW row lands as 'pending_review' (not visible in the app).
  * Free launch: --approve, --approve-id and re-runs of a live row are refused unless the
    episode's access is 'free' and its series is not exclusive (a short: its series is not
    exclusive and its linked episode, if any, is free). The app shows nothing else.
  * Re-running for a row that is already 'published' keeps it published
    (fixing a typo never pulls a live episode from the app).
  * publish_at must include a timezone (e.g. +05:30 or Z); naive times are rejected.
  * Every --video run creates a new media version folder (v/<id>/<ver>/) with a
    fresh AES key, so phones/CDNs never mix old and new segments. Posters and
    clips get content-hashed names for the same reason.

See ../../docs/CONTENT_CONTRACT.md for every field.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import mimetypes
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

MEDIA_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "media")
sys.path.insert(0, os.path.abspath(MEDIA_DIR))

ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{1,80}$")
CODE_RE = re.compile(r"^K[0-9]{2,5}$")
ACCESS = {"free", "ad", "premium"}
BUCKET = "media"

EPISODE_FIELDS = {
    "id", "series_id", "episode_number", "title", "title_en", "summary", "summary_en",
    "cliffhanger", "cliffhanger_en", "app_code", "part_label", "part_label_en", "access",
    "likes", "duration_sec", "aspect_ratio", "tags", "publish_at",
}
SHORT_FIELDS = {
    "id", "series_id", "episode_id", "title", "title_en", "caption", "caption_en",
    "likes", "duration_sec", "publish_at",
}


def env(name: str) -> str:
    v = os.environ.get(name, "").strip()
    if not v:
        sys.exit(f"Missing environment variable {name}")
    return v


def secret_key() -> str:
    """SUPABASE_SECRET_KEY (sb_secret_...), else the legacy SUPABASE_SERVICE_ROLE_KEY."""
    from supabase_rest import secret_key_from_env, warn_if_legacy_key  # noqa: E402
    v = secret_key_from_env()
    warn_if_legacy_key()
    if not v:
        sys.exit("Missing environment variable SUPABASE_SECRET_KEY (sb_secret_...; legacy: SUPABASE_SERVICE_ROLE_KEY)")
    return v


def request(method: str, url: str, key: str, body=None, headers: dict | None = None):
    from supabase_rest import key_headers  # noqa: E402
    h = key_headers(key)  # apikey only for sb_secret_ keys (+ Bearer for a legacy JWT key)
    h.update(headers or {})
    req = urllib.request.Request(url, data=body, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            data = r.read()
            return json.loads(data) if data else None
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {url} failed: HTTP {e.code} {e.read().decode(errors='replace')}")


def file_hash(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()[:12]


def upload(base: str, key: str, local_path: str, folder: str, name: str) -> str:
    """Streams the file to Supabase Storage under a content-hashed name and
    returns its public URL. Same content = same path (idempotent re-runs);
    new content = new path (no stale caches)."""
    if not os.path.isfile(local_path):
        sys.exit(f"File not found: {local_path}")
    ext = os.path.splitext(local_path)[1].lower() or ".bin"
    remote = f"{folder}/{name}-{file_hash(local_path)}{ext}"
    ctype = mimetypes.guess_type(local_path)[0] or "application/octet-stream"
    url = f"{base}/storage/v1/object/{BUCKET}/{urllib.parse.quote(remote)}"
    with open(local_path, "rb") as f:
        request("POST", url, key, f, {
            "Content-Type": ctype,
            "Content-Length": str(os.path.getsize(local_path)),
            "x-upsert": "true",
            # Safe to cache forever: the name changes whenever the content does.
            "Cache-Control": "public, max-age=31536000, immutable",
        })
    return f"{base}/storage/v1/object/public/{BUCKET}/{urllib.parse.quote(remote)}"


def r2_configured() -> bool:
    return bool(os.environ.get("R2_ACCESS_KEY_ID") and os.environ.get("MEDIA_BASE_URL"))


def media_base() -> str:
    base = env("MEDIA_BASE_URL").rstrip("/")
    if not base.startswith("https://"):
        sys.exit("MEDIA_BASE_URL must start with https://")
    return base


def upload_public_r2(client, local_path: str, folder: str) -> str:
    """Uploads a public asset (poster/clip) to R2 under p/<folder>/<hash><ext>; returns its URL."""
    import package_hls  # noqa: E402  (stdlib + ffmpeg helper from ../media)
    if not os.path.isfile(local_path):
        sys.exit(f"File not found: {local_path}")
    ext = os.path.splitext(local_path)[1].lower() or ".bin"
    key = f"p/{folder}/{package_hls.short_hash(local_path)}{ext}"
    ctype = package_hls.CONTENT_TYPES.get(ext) or mimetypes.guess_type(local_path)[0] or "application/octet-stream"
    client.put(key, local_path, ctype, package_hls.IMMUTABLE)
    return f"{media_base()}/{key}"


def package_to_r2(args, row: dict, short: bool) -> None:
    """--video: encrypted HLS + key to R2; fills media_path/media_ver/duration/poster/clip on `row`."""
    import package_hls  # noqa: E402
    from r2 import R2Client  # noqa: E402
    if not os.path.isfile(args.video):
        sys.exit(f"File not found: {args.video}")
    base = media_base()
    client = R2Client.from_env()
    kind = "short" if short else "episode"
    code = row.get("app_code") or ""
    wm = "Kahani app" + (f"\nCode {code}" if code else "")
    want_clip = not short and not args.clip and not args.no_clip
    try:
        pkg = package_hls.package(args.video, row["id"], kind, watermark=wm,
                                  make_clip=want_clip, make_poster=not args.poster)
        package_hls.upload(pkg, client)
    except package_hls.PackageError as e:
        sys.exit(f"Packaging failed: {e}")
    try:
        row["media_path"] = pkg.media_path
        row["media_ver"] = pkg.ver
        row["video_url"] = ""  # app gets a short-lived token URL from video-token instead
        if not row.get("duration_sec"):
            row["duration_sec"] = pkg.duration_sec
        if pkg.poster_key:
            row["poster_url"] = f"{base}/{pkg.poster_key}"
        if pkg.clip_key:
            row["clip_url"] = f"{base}/{pkg.clip_key}"
        if args.poster:
            row["poster_url"] = upload_public_r2(client, args.poster, f"{kind}/{row['id']}")
        if args.clip and not short:
            row["clip_url"] = upload_public_r2(client, args.clip, f"clip/{row['id']}")
    finally:
        package_hls.cleanup(pkg)


def publish_catalog() -> None:
    """Asks the publish-catalog Edge Function to rebuild catalog/v1.json (best effort)."""
    from supabase_rest import Supabase, SupabaseError  # noqa: E402
    try:
        res = Supabase.from_env().publish_catalog()
        print(json.dumps({"catalog": "published", "result": res}, ensure_ascii=False))
    except SupabaseError as e:
        print(json.dumps({"catalog": "NOT published", "error": str(e),
                          "fix": "click 'Publish catalog now' in the admin panel"}), file=sys.stderr)


def parse_publish_at(value) -> str:
    try:
        dt = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        raise ValueError("publish_at: ISO 8601 with timezone, e.g. 2026-12-06T06:00:00+05:30")
    if dt.tzinfo is None or dt.utcoffset() is None:
        raise ValueError("publish_at: must include a timezone (+05:30 or Z); naive times are ambiguous")
    return dt.astimezone(timezone.utc).isoformat()


def validate(meta: dict, short: bool) -> None:
    errors = []
    if not ID_RE.match(str(meta.get("id", ""))):
        errors.append("id: lowercase letters, digits, - or _ (e.g. mahabharat-untold-09)")
    if not ID_RE.match(str(meta.get("series_id", ""))):
        errors.append("series_id: required, must exist in the series table")
    if not str(meta.get("title", "")).strip():
        errors.append("title: required (Hindi)")
    if not isinstance(meta.get("duration_sec", 0), int) or meta.get("duration_sec", 0) < 0:
        errors.append("duration_sec: whole seconds")
    if not isinstance(meta.get("likes", 0), int) or meta.get("likes", 0) < 0:
        errors.append("likes: whole number >= 0")
    if "publish_at" in meta:
        try:
            parse_publish_at(meta["publish_at"])
        except ValueError as e:
            errors.append(str(e))
    if not short:
        if not isinstance(meta.get("episode_number"), int) or meta["episode_number"] < 1:
            errors.append("episode_number: required integer >= 1")
        if meta.get("access", "free") not in ACCESS:
            errors.append(f"access: one of {sorted(ACCESS)}")
        code = meta.get("app_code")
        if code not in (None, "") and not CODE_RE.match(str(code)):
            errors.append("app_code: K followed by 2-5 digits, e.g. K482")
        if code and not (meta.get("part_label") or meta.get("part_label_en")):
            errors.append("part_label / part_label_en: set (e.g. 'भाग 2' / 'Part 2') when app_code is set")
        ar = meta.get("aspect_ratio", 9 / 16)
        if not isinstance(ar, (int, float)) or not 0.3 <= ar <= 3:
            errors.append("aspect_ratio: width/height, e.g. 0.5625 for 9:16")
        if "tags" in meta and not (isinstance(meta["tags"], list) and all(isinstance(t, str) for t in meta["tags"])):
            errors.append("tags: list of strings")
    if errors:
        sys.exit("Invalid metadata:\n  - " + "\n  - ".join(errors))


def get_row(base: str, key: str, table: str, row_id: str, select: str = "*"):
    url = f"{base}/rest/v1/{table}?id=eq.{urllib.parse.quote(str(row_id))}&select={select}"
    rows = request("GET", url, key, headers={"Accept": "application/json"}) or []
    return rows[0] if rows else None


def require_series(base: str, key: str, series_id: str) -> None:
    if not get_row(base, key, "series", series_id, "id"):
        sys.exit(f"series_id '{series_id}' does not exist. Add it in Supabase > Table Editor > series first.")


def launch_issue(base: str, key: str, row: dict, short: bool):
    """Why `row` must not go live in the free launch app, or None. Same rule as the admin
    panel and the admin_review RPC: only free episodes of non-exclusive series."""
    series = get_row(base, key, "series", row.get("series_id", ""), "id,exclusive") or {}
    if series.get("exclusive") is True:
        return f"series '{row.get('series_id')}' is exclusive, and the free launch app hides exclusive series"
    if not short:
        if row.get("access", "free") != "free":
            return f"access is '{row.get('access')}', and the free launch app shows only free episodes"
        return None
    if row.get("episode_id"):
        ep = get_row(base, key, "episodes", row["episode_id"], "id,access,series_id") or {}
        if ep.get("access", "free") != "free":
            return f"linked episode '{row['episode_id']}' is not free, and the free launch app hides it"
        ep_series = get_row(base, key, "series", ep.get("series_id", ""), "id,exclusive") or {}
        if ep_series.get("exclusive") is True:
            return f"linked episode '{row['episode_id']}' is in an exclusive series, hidden in the free launch app"
    return None


def publish(args) -> None:
    base = env("SUPABASE_URL").rstrip("/")
    key = secret_key()
    table = "shorts" if args.short else "episodes"
    with open(args.meta, encoding="utf-8") as f:
        meta = json.load(f)
    validate(meta, args.short)
    allowed = SHORT_FIELDS if args.short else EPISODE_FIELDS
    row = {k: v for k, v in meta.items() if k in allowed}
    row_id = row["id"]
    require_series(base, key, row["series_id"])
    if not args.short:
        row["app_code"] = (row.get("app_code") or None)  # '' -> NULL (unique column)
    # Checked before any upload: never publish (or keep live) what the free app hides.
    current = get_row(base, key, table, row_id, "id,status,episode_id" if args.short else "id,status,access")
    if args.approve or (current is not None and current.get("status") == "published"):
        issue = launch_issue(base, key, {**(current or {}), **row}, args.short)
        if issue:
            sys.exit(f"Not published: {issue}. Set access to free and use a non-exclusive series.")

    folder = f"{table}/{row_id}"
    if args.video_url:
        # Legacy / demo: a public URL stored as-is (no token protection).
        if not args.video_url.startswith("https://"):
            sys.exit("--video-url must start with https://")
        row["video_url"] = args.video_url
        if args.poster:
            if r2_configured():
                from r2 import R2Client  # noqa: E402
                row["poster_url"] = upload_public_r2(R2Client.from_env(), args.poster,
                                                     f"{'short' if args.short else 'episode'}/{row_id}")
            else:
                row["poster_url"] = upload(base, key, args.poster, folder, "poster")
        if args.clip and not args.short:
            row["clip_url"] = upload(base, key, args.clip, folder, "clip")
    else:
        package_to_r2(args, row, args.short)

    row["publish_at"] = parse_publish_at(row["publish_at"]) if "publish_at" in row \
        else datetime.now(timezone.utc).isoformat()
    row["source"] = "hermes"

    if args.approve:
        row["status"] = "published"
    elif current is None:
        row["status"] = "pending_review"
    elif current.get("status") == "published":
        pass  # keep it live: never unpublish on a re-run
    else:
        row["status"] = "pending_review"

    url = f"{base}/rest/v1/{table}?on_conflict=id"
    request("POST", url, key, json.dumps(row, ensure_ascii=False).encode("utf-8"), {
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates,return=minimal",
    })
    status = row.get("status", current.get("status") if current else "pending_review")
    print(json.dumps({"ok": True, "table": table, "id": row_id, "status": status,
                      "updated": current is not None, "media_path": row.get("media_path"),
                      "media_ver": row.get("media_ver"), "video_url": row.get("video_url")}, ensure_ascii=False))
    if not args.no_catalog:
        publish_catalog()


def approve(row_id: str, short: bool, catalog: bool = True) -> None:
    base = env("SUPABASE_URL").rstrip("/")
    key = secret_key()
    table = "shorts" if short else "episodes"
    current = get_row(base, key, table, row_id)
    if current is None:
        sys.exit(f"No {table} row with id '{row_id}'")
    issue = launch_issue(base, key, current, short)
    if issue:
        sys.exit(f"Not published: {issue}. Set access to free and use a non-exclusive series.")
    url = f"{base}/rest/v1/{table}?id=eq.{urllib.parse.quote(row_id)}"
    request("PATCH", url, key, json.dumps({"status": "published"}).encode(),
            {"Content-Type": "application/json", "Prefer": "return=minimal"})
    print(json.dumps({"ok": True, "table": table, "id": row_id, "status": "published"}))
    if catalog:
        publish_catalog()


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--meta", help="episode (or short) JSON file")
    p.add_argument("--short", action="store_true", help="publish to the Shorts feed instead of episodes")
    p.add_argument("--video", help="video file (any mp4/mov; packaged to encrypted HLS on R2; needs ffmpeg)")
    p.add_argument("--video-url", help="LEGACY: public https URL of a video already online (not protected)")
    p.add_argument("--poster", help="poster image (jpg/webp, 1080x1920); default: frame from the video")
    p.add_argument("--clip", help="15-second clip for Status/Story sharing (episodes); default: auto + watermark")
    p.add_argument("--no-clip", action="store_true", help="do not auto-generate the share clip")
    p.add_argument("--no-catalog", action="store_true", help="do not call publish-catalog afterwards")
    p.add_argument("--approve", action="store_true",
                   help="publish immediately (skip review); free episodes of non-exclusive series only")
    p.add_argument("--approve-id", help="approve an already uploaded row by id")
    p.add_argument("--check", action="store_true", help="only validate --meta, upload nothing")
    a = p.parse_args()

    if a.approve_id:
        approve(a.approve_id, a.short, not a.no_catalog)
    elif a.meta and a.check:
        with open(a.meta, encoding="utf-8") as f:
            validate(json.load(f), a.short)
        print("metadata ok")
    elif a.meta and a.video and a.video_url:
        sys.exit("Use either --video or --video-url, not both")
    elif a.meta and (a.video or a.video_url):
        publish(a)
    else:
        p.print_help()
        sys.exit(2)


if __name__ == "__main__":
    main()
