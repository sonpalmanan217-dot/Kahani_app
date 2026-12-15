#!/usr/bin/env python3
"""OWNER-ONLY: re-package an episode (or Short) that is already live, from its original video.

Use it after the rendition ladder changes (e.g. the 1080p rung): versions packaged
earlier keep their old rungs, and the raw uploads were deleted after packaging, so
the original file has to come from your own copy.

  1. reads the row (episodes / shorts) and checks the file looks like the same video
     (duration within 2 s or 5 % of duration_sec; --force-duration to skip)
  2. package_hls.package(): NEW <ver> folder, fresh AES-128 key, current ladder
     (1080p only when the file is at least 1080x1920)
  3. verify(): every rung decodes with the key, a raw segment does not without it
  4. uploads segments + key first, playlists last (nothing is overwritten: new <ver>)
  5. points the row at the new version: media_path, media_ver. Only if media_ver is
     still the one read in step 1, so a video uploaded meanwhile in the admin panel
     is never replaced. status, access, title, duration_sec, poster_url and
     clip_url are kept (an empty poster_url / clip_url is filled in)
  6. calls the `publish-catalog` Edge Function (--no-catalog to skip)

The old v|s/<id>/<old ver>/ folder and its key stay in R2, so phones that are mid-play
finish normally. Delete them later from R2 if you want the space back.

Environment (owner's machine or the packaging server only, never an agent's machine):
  SUPABASE_URL, SUPABASE_SECRET_KEY                    (see supabase_rest.py)
  R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET   (see r2.py)
  MEDIA_BASE_URL                                       only used to fill an empty poster_url / clip_url

Usage:
  python3 repackage.py original.mp4 --id <episode id> --dry-run       # local only: package + verify, no keys needed
  python3 repackage.py original.mp4 --id <episode id>                 # upload, switch the row, publish catalog
  python3 repackage.py clip.mp4 --id sh-karna --kind short
  python3 repackage.py ep.mp4 --id x --new-poster --new-clip --clip-start 12   # also replace poster / share clip
  Several episodes: add --no-catalog to each, then run the last one without it (or use
  "Publish catalog now" in the admin panel).
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
import tempfile
from typing import Any, Callable, Dict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import package_hls  # noqa: E402
from r2 import R2Client, R2Error  # noqa: E402
from supabase_rest import Supabase, SupabaseError, eq  # noqa: E402

TABLE = {"episode": "episodes", "short": "shorts"}


def same_length(file_sec: float, row_sec: int) -> bool:
    """True when the file's duration matches the row's duration_sec (2 s or 5 %)."""
    return row_sec <= 0 or abs(file_sec - row_sec) <= max(2.0, 0.05 * row_sec)


def repackage(src: str, item_id: str, sb: Any, r2: Any, kind: str = "episode", media_base: str = "",
              new_poster: bool = False, new_clip: bool = False, clip_start: float = 0.0,
              check_duration: bool = True,
              packager: Callable[..., package_hls.Package] = package_hls.package) -> Dict[str, Any]:
    """Packages `src` as a new version of a live row and switches the row to it.
    Raises ValueError (nothing switched) or package_hls.PackageError."""
    if kind not in TABLE:
        raise ValueError(f"unknown kind {kind!r}")
    table = TABLE[kind]
    rows = sb.select(table, f"id={eq(item_id)}&select=*")
    if not rows:
        raise ValueError(f"{table} row '{item_id}' not found")
    row = rows[0]
    old_path, old_ver = row.get("media_path") or "", row.get("media_ver") or ""
    if not old_path:
        raise ValueError(f"'{item_id}' has no packaged video yet: upload it in the admin panel "
                         "or use ../hermes/publish_episode.py --video")
    if not os.path.isfile(src):
        raise ValueError(f"input not found: {src}")
    file_sec = float(package_hls.probe(src)["duration"])  # type: ignore[arg-type]
    row_sec = int(row.get("duration_sec") or 0)
    if check_duration and not same_length(file_sec, row_sec):
        raise ValueError(f"{os.path.basename(src)} is {file_sec:.0f} s but '{item_id}' is {row_sec} s: "
                         "is it the right file? (--force-duration to package it anyway)")

    make_poster = new_poster or not (row.get("poster_url") or "").strip()
    make_clip = kind == "episode" and (new_clip or ("clip_url" in row and not (row.get("clip_url") or "").strip()))
    if (make_poster or make_clip) and not media_base.startswith(("https://", "http://")):
        raise ValueError("MEDIA_BASE_URL is needed to store a new poster or share clip URL")
    code = row.get("app_code") or ""
    work = tempfile.mkdtemp(prefix=f"kahani-repackage-{item_id}-")
    try:
        pkg = packager(src, item_id, kind, out_dir=os.path.join(work, "pkg"),
                       watermark="Kahani app" + (f"\nCode {code}" if code else ""),
                       make_clip=make_clip, make_poster=make_poster, clip_start=clip_start)
        package_hls.verify(pkg)  # never switch a live row to a version that does not decode
        package_hls.upload(pkg, r2)

        base = media_base.rstrip("/")
        update: Dict[str, Any] = {"media_path": pkg.media_path, "media_ver": pkg.ver}
        if not row_sec:
            update["duration_sec"] = pkg.duration_sec
        if make_poster and pkg.poster_key:
            update["poster_url"] = f"{base}/{pkg.poster_key}"
        if make_clip and pkg.clip_key:
            update["clip_url"] = f"{base}/{pkg.clip_key}"
        # Only if nobody replaced the video while this was encoding.
        guard = f"media_ver={eq(old_ver)}" if old_ver else "media_ver=is.null"
        if not sb.patch(table, f"id={eq(item_id)}&{guard}", update, returning=True):
            raise ValueError(f"'{item_id}' changed while encoding (media_ver is no longer {old_ver or 'empty'}); "
                             f"the row was not switched. The unused upload is {pkg.media_prefix}")
        return {"id": item_id, "kind": kind, "old_media_path": old_path, "media_path": pkg.media_path,
                "media_ver": pkg.ver, "renditions": pkg.renditions,
                **{k: v for k, v in update.items() if k in ("poster_url", "clip_url", "duration_sec")}}
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("input", help="the ORIGINAL video (best quality you have; 1080x1920 gets the 1080p rung)")
    p.add_argument("--id", required=True, help="episode or short id (as in Supabase)")
    p.add_argument("--kind", choices=["episode", "short"], default="episode")
    p.add_argument("--dry-run", action="store_true",
                   help="package + verify locally only (no Supabase, no R2); shows which rungs the file gets")
    p.add_argument("--new-poster", action="store_true", help="also replace poster_url with a frame of this file")
    p.add_argument("--new-clip", action="store_true", help="also replace clip_url with a new 15 s share clip")
    p.add_argument("--clip-start", type=float, default=0.0, help="share clip start second (with --new-clip)")
    p.add_argument("--force-duration", action="store_true", help="skip the same-duration check")
    p.add_argument("--no-catalog", action="store_true", help="do not call publish-catalog afterwards")
    a = p.parse_args()

    try:
        package_hls.need_tools()
        if a.dry_run:
            pkg = package_hls.package(a.input, a.id, a.kind, make_clip=False, make_poster=False)
            try:
                result: Dict[str, Any] = {"dry_run": True, "id": a.id, "renditions": pkg.renditions,
                                          "duration_sec": pkg.duration_sec, "verify": package_hls.verify(pkg)}
            finally:
                package_hls.cleanup(pkg)
            print(json.dumps(result, indent=2))
            return
        sb, r2 = Supabase.from_env(), R2Client.from_env()
        result = repackage(a.input, a.id, sb, r2, a.kind, os.environ.get("MEDIA_BASE_URL", "").strip(),
                           new_poster=a.new_poster, new_clip=a.new_clip, clip_start=a.clip_start,
                           check_duration=not a.force_duration)
    except (ValueError, package_hls.PackageError, SupabaseError, R2Error) as e:
        sys.exit(f"Re-package failed: {e}")
    if not a.no_catalog:
        try:
            sb.publish_catalog()
            result["catalog_published"] = True
        except Exception as e:  # noqa: BLE001 — the row is switched; the catalog can be republished
            result["catalog_published"] = False
            print(f"publish-catalog failed ({e}); use 'Publish catalog now' in the admin panel", file=sys.stderr)
    print(json.dumps(result, indent=2))



if __name__ == "__main__":
    main()
