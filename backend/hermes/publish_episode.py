#!/usr/bin/env python3
"""Publish one Kahani story video from the Hermes agent to the app.

Uploads the full video (and its poster image) to Supabase Storage, then adds
or updates the episode row. If the video is already on a video CDN, pass
--video-url instead of --video and nothing is uploaded for it.
Python 3.9+, standard library only.

Environment (keep these on the Hermes server only, never in the app):
  SUPABASE_URL               e.g. https://abcd.supabase.co
  SUPABASE_SERVICE_ROLE_KEY  Supabase > Project Settings > API > service_role

Usage:
  python3 publish_episode.py --meta episode.json --video story.mp4 --poster poster.jpg [--approve]
  python3 publish_episode.py --meta episode.json --video-url https://cdn.example.com/story.mp4 --poster poster.jpg

Without --approve the episode lands as 'pending_review' and does not show in
the app until you set status = 'published' (Supabase Table Editor), or run:
  python3 publish_episode.py --approve-id ramayan-05

See ../../docs/CONTENT_CONTRACT.md for every field.
"""

from __future__ import annotations

import argparse
import json
import mimetypes
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

PAGES = {"katha_untold", "ansuni_kathayein"}
ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{1,80}$")
BUCKET = "media"


def env(name: str) -> str:
    v = os.environ.get(name, "").strip()
    if not v:
        sys.exit(f"Missing environment variable {name}")
    return v


def request(method: str, url: str, key: str, body=None, headers: dict | None = None):
    h = {"apikey": key, "Authorization": f"Bearer {key}"}
    h.update(headers or {})
    req = urllib.request.Request(url, data=body, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            data = r.read()
            return json.loads(data) if data else None
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {url} failed: HTTP {e.code} {e.read().decode(errors='replace')}")


def upload(base: str, key: str, local_path: str, remote_path: str) -> str:
    """Streams the file (videos can be large) to Supabase Storage; returns its public URL."""
    ctype = mimetypes.guess_type(local_path)[0] or "application/octet-stream"
    size = os.path.getsize(local_path)
    url = f"{base}/storage/v1/object/{BUCKET}/{urllib.parse.quote(remote_path)}"
    with open(local_path, "rb") as f:
        request("POST", url, key, f, {
            "Content-Type": ctype,
            "Content-Length": str(size),
            "x-upsert": "true",
            "Cache-Control": "max-age=31536000",
        })
    return f"{base}/storage/v1/object/public/{BUCKET}/{urllib.parse.quote(remote_path)}"


def validate(meta: dict) -> None:
    errors = []
    if not ID_RE.match(str(meta.get("id", ""))):
        errors.append("id: lowercase letters, digits, - or _ (e.g. ramayan-05)")
    if meta.get("page") not in PAGES:
        errors.append(f"page: one of {sorted(PAGES)}")
    if not str(meta.get("title", "")).strip():
        errors.append("title: required (Hindi)")
    if meta.get("series_id") and not isinstance(meta.get("episode_number"), int):
        errors.append("episode_number: required integer when series_id is set")
    ar = meta.get("aspect_ratio", 9 / 16)
    if not isinstance(ar, (int, float)) or not 0.3 <= ar <= 3:
        errors.append("aspect_ratio: width/height, e.g. 0.5625 for 9:16 reels or 1.7778 for 16:9")
    if not isinstance(meta.get("duration_sec", 0), int) or meta.get("duration_sec", 0) < 0:
        errors.append("duration_sec: whole seconds of the full video")
    if "publish_at" in meta:
        try:
            datetime.fromisoformat(str(meta["publish_at"]).replace("Z", "+00:00"))
        except ValueError:
            errors.append("publish_at: ISO 8601, e.g. 2026-12-06T06:00:00+05:30")
    if errors:
        sys.exit("Invalid episode metadata:\n  - " + "\n  - ".join(errors))


ALLOWED = {
    "id", "page", "series_id", "episode_number", "title", "title_latin", "summary",
    "duration_sec", "aspect_ratio", "tags", "premium_only", "publish_at",
}


def publish(args) -> None:
    base = env("SUPABASE_URL").rstrip("/")
    key = env("SUPABASE_SERVICE_ROLE_KEY")
    with open(args.meta, encoding="utf-8") as f:
        meta = json.load(f)
    validate(meta)
    row = {k: v for k, v in meta.items() if k in ALLOWED}
    ep_id = row["id"]

    if args.video_url:
        if not args.video_url.startswith("https://"):
            sys.exit("--video-url must start with https://")
        row["video_url"] = args.video_url
    else:
        ext = os.path.splitext(args.video)[1].lower() or ".mp4"
        row["video_url"] = upload(base, key, args.video, f"episodes/{ep_id}/video{ext}")
    if args.poster:
        pext = os.path.splitext(args.poster)[1].lower() or ".jpg"
        row["poster_url"] = upload(base, key, args.poster, f"episodes/{ep_id}/poster{pext}")
    row.setdefault("publish_at", datetime.now(timezone.utc).isoformat())
    row["status"] = "published" if args.approve else "pending_review"
    row["source"] = "hermes"

    url = f"{base}/rest/v1/episodes?on_conflict=id"
    request("POST", url, key, json.dumps(row).encode(), {
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates,return=minimal",
    })
    print(json.dumps({"ok": True, "id": ep_id, "status": row["status"], "video_url": row["video_url"]}))


def approve(ep_id: str) -> None:
    base = env("SUPABASE_URL").rstrip("/")
    key = env("SUPABASE_SERVICE_ROLE_KEY")
    url = f"{base}/rest/v1/episodes?id=eq.{urllib.parse.quote(ep_id)}"
    request("PATCH", url, key, json.dumps({"status": "published"}).encode(),
            {"Content-Type": "application/json", "Prefer": "return=minimal"})
    print(json.dumps({"ok": True, "id": ep_id, "status": "published"}))


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--meta", help="episode JSON file")
    p.add_argument("--video", help="full story video file (mp4, H.264 + AAC; 9:16 like the reels)")
    p.add_argument("--video-url", help="https URL of a video already on a CDN (uploads nothing for the video)")
    p.add_argument("--poster", help="thumbnail image (jpg/webp, 1080x1920 for 9:16)")
    p.add_argument("--approve", action="store_true", help="publish immediately (skip review)")
    p.add_argument("--approve-id", help="approve an already uploaded episode by id")
    p.add_argument("--check", action="store_true", help="only validate --meta, upload nothing")
    a = p.parse_args()

    if a.approve_id:
        approve(a.approve_id)
    elif a.meta and a.check:
        with open(a.meta, encoding="utf-8") as f:
            validate(json.load(f))
        print("metadata ok")
    elif a.meta and (a.video or a.video_url):
        publish(a)
    else:
        p.print_help()
        sys.exit(2)


if __name__ == "__main__":
    main()
