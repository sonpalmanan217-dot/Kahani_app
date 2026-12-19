#!/usr/bin/env python3
"""Small WebP copies of every poster, named so the app can find them without a DB field.

Naming rule (the app derives the variant URL from poster_url with the same rule):

    p/<episode|short|series|genre>/<id>/<stem>.<jpg|jpeg|png|webp>     original (kept as is)
    p/<...>/<id>/<stem>_w240.webp                                     240 px wide, WebP q70 (cards, ~10 KB)
    p/<...>/<id>/<stem>_w720.webp                                     720 px wide, WebP q75 (full screen, ~70 KB)

Never upscaled: a source narrower than 720 px gives a _w720 file at the source
width. Uploaded with `Cache-Control: public, max-age=31536000, immutable` and
Content-Type image/webp (the Worker also serves /p/ as immutable). Originals are
never changed or deleted.

Encoder (first one available): ffmpeg built with libwebp (Ubuntu's apt ffmpeg),
then `cwebp` (apt install webp / brew install webp), then Pillow if importable.
Python 3.9+ standard library otherwise.

Environment (same as the packager, see r2.py): R2_ACCOUNT_ID, R2_ACCESS_KEY_ID,
R2_SECRET_ACCESS_KEY, R2_BUCKET.

Usage:
  python3 poster_variants.py --dry-run                     # list posters that miss a variant
  python3 poster_variants.py                               # backfill: make every missing variant
  python3 poster_variants.py --prefix p/series/            # one folder only
  python3 poster_variants.py --key p/episode/ep-1/ab12.jpg  # one poster
  python3 poster_variants.py --key ... --force             # remake even if the variants exist
  python3 poster_variants.py --local poster.jpg --out /tmp/v   # just write the files locally (no R2)

Idempotent: a variant that already exists is skipped, so it is safe to re-run or
to run from cron. package_incoming.py runs the same sweep every 15 minutes while
idle, so posters uploaded by the admin panel or by Hermes get variants even
when nothing else made them.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from typing import Callable, Dict, Iterable, List, Optional, Set, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# tag, max width, quality (0-100)
VARIANTS: Tuple[Tuple[str, int, int], ...] = (("w240", 240, 70), ("w720", 720, 75))
POSTER_PREFIXES: Tuple[str, ...] = ("p/episode/", "p/short/", "p/series/", "p/genre/")
IMMUTABLE = "public, max-age=31536000, immutable"
WEBP = "image/webp"
MAX_SOURCE_BYTES = 25 * 1024 * 1024  # admin uploads are capped at 15 MB
_ORIGINAL_RE = re.compile(
    r"^p/(?:episode|short|series|genre)/[A-Za-z0-9_-]{1,120}/(?P<stem>[A-Za-z0-9_-]{1,100})\.(?:jpg|jpeg|png|webp)$")
_VARIANT_STEM_RE = re.compile(r"_w\d+$")


class VariantError(RuntimeError):
    pass


def is_original(key: str) -> bool:
    """True for a poster key the variants are made from (not a variant itself, not a clip)."""
    m = _ORIGINAL_RE.match(key)
    return bool(m) and not _VARIANT_STEM_RE.search(m.group("stem"))


def variant_key(key: str, tag: str) -> str:
    """p/episode/x/ab12.jpg + w240 -> p/episode/x/ab12_w240.webp"""
    stem, _ext = os.path.splitext(key)
    return f"{stem}_{tag}.webp"


def variant_keys(key: str) -> List[str]:
    return [variant_key(key, tag) for tag, _w, _q in VARIANTS]


def log(msg: str, **kv: object) -> None:
    print(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "msg": msg, **kv},
                     ensure_ascii=False), flush=True)


# ------------------------------------------------------------------ encoding --

def _run(cmd: List[str]) -> str:
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=300)
    if p.returncode != 0:
        tail = "\n".join(p.stderr.strip().splitlines()[-8:])
        raise VariantError(f"{os.path.basename(cmd[0])} failed ({p.returncode}): {tail}")
    return p.stdout


def _has_pillow() -> bool:
    return importlib.util.find_spec("PIL") is not None


def pick_encoder() -> str:
    """'ffmpeg' (with libwebp), 'cwebp' or 'pillow'. Raises VariantError if none."""
    forced = os.environ.get("KAHANI_WEBP_ENCODER", "").strip()
    if forced:
        return forced
    if shutil.which("ffmpeg"):
        p = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, text=True)
        if "libwebp" in p.stdout:
            return "ffmpeg"
    if shutil.which("cwebp"):
        return "cwebp"
    if _has_pillow():
        return "pillow"
    raise VariantError("No WebP encoder: install ffmpeg with libwebp (apt install ffmpeg), "
                       "or cwebp (apt install webp / brew install webp), or Pillow")


def image_size(path: str) -> Tuple[int, int]:
    """(width, height) of an image file, as stored."""
    if shutil.which("ffprobe"):
        out = _run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                    "stream=width,height", "-of", "json", path])
        streams = json.loads(out or "{}").get("streams") or []
        if streams and streams[0].get("width"):
            return int(streams[0]["width"]), int(streams[0]["height"])
    if _has_pillow():
        from PIL import Image  # type: ignore
        with Image.open(path) as im:
            return im.size
    raise VariantError(f"cannot read the size of {path} (install ffprobe or Pillow)")


def encode_webp(src: str, dst: str, width: int, quality: int, encoder: Optional[str] = None,
                src_width: Optional[int] = None) -> int:
    """Writes `src` as WebP at min(width, source width), keeping the aspect ratio.
    Returns the output width."""
    encoder = encoder or pick_encoder()
    sw = src_width or image_size(src)[0]
    w = max(1, min(width, sw))
    if encoder == "ffmpeg":
        _run(["ffmpeg", "-y", "-hide_banner", "-v", "error", "-i", src, "-frames:v", "1",
              "-vf", f"scale={w}:-1:flags=lanczos", "-c:v", "libwebp", "-quality", str(quality),
              "-compression_level", "6", dst])
    elif encoder == "cwebp":
        cmd = ["cwebp", "-quiet", "-q", str(quality), "-m", "6", "-metadata", "none"]
        if w != sw:
            cmd += ["-resize", str(w), "0"]
        _run(cmd + [src, "-o", dst])
    elif encoder == "pillow":
        from PIL import Image, ImageOps  # type: ignore
        with Image.open(src) as im:
            im = ImageOps.exif_transpose(im)
            if im.mode not in ("RGB", "RGBA"):
                im = im.convert("RGBA" if "A" in im.getbands() else "RGB")
            if im.width != w:
                im = im.resize((w, max(1, round(im.height * w / im.width))), Image.LANCZOS)
            im.save(dst, "WEBP", quality=quality, method=6)
    else:
        raise VariantError(f"unknown encoder {encoder!r}")
    if not os.path.isfile(dst) or os.path.getsize(dst) == 0:
        raise VariantError(f"{encoder} wrote no output for {src}")
    return w


# EXIF orientation -> ffmpeg filter that turns the stored pixels upright
# (same transforms as Pillow's ImageOps.exif_transpose).
_ORIENT_FILTERS = {2: "hflip", 3: "hflip,vflip", 4: "vflip", 5: "transpose=0",
                   6: "transpose=1", 7: "transpose=3", 8: "transpose=2"}


def _tiff_orientation(t: bytes) -> int:
    if len(t) < 8:
        return 1
    order = {b"II": "little", b"MM": "big"}.get(t[:2])
    if order is None:
        return 1
    off = int.from_bytes(t[4:8], order)  # type: ignore[arg-type]
    if off + 2 > len(t):
        return 1
    for j in range(int.from_bytes(t[off:off + 2], order)):  # type: ignore[arg-type]
        e = off + 2 + 12 * j
        if e + 12 > len(t):
            break
        if int.from_bytes(t[e:e + 2], order) == 0x0112:  # type: ignore[arg-type]
            v = int.from_bytes(t[e + 8:e + 10], order)  # type: ignore[arg-type]
            return v if 1 <= v <= 8 else 1
    return 1


def jpeg_orientation(path: str) -> int:
    """EXIF orientation (1-8) of a JPEG file; 1 for anything else or no tag.
    Pure Python, so it works without Pillow."""
    try:
        with open(path, "rb") as f:
            data = f.read(256 * 1024)
    except OSError:
        return 1
    if data[:2] != b"\xff\xd8":
        return 1
    i = 2
    while i + 4 <= len(data):
        if data[i] != 0xFF:
            return 1
        marker = data[i + 1]
        if marker == 0xFF:  # fill byte
            i += 1
            continue
        if marker in (0xD9, 0xDA):  # end of image / start of scan: no EXIF before it
            return 1
        seglen = int.from_bytes(data[i + 2:i + 4], "big")
        if marker == 0xE1 and data[i + 4:i + 10] == b"Exif\x00\x00":
            return _tiff_orientation(data[i + 10:i + 2 + seglen])
        i += 2 + seglen
    return 1


def upright_source(src: str, work_dir: str) -> str:
    """`src`, or an upright PNG copy of it when it is a JPEG with an EXIF rotation.
    cwebp (and ffmpeg without autorotate) ignore the tag, and image_size reads the
    stored size, so a phone photo would otherwise give sideways variants."""
    orientation = jpeg_orientation(src)
    if orientation == 1:
        return src
    os.makedirs(work_dir, exist_ok=True)
    dst = os.path.join(work_dir, "upright.png")
    if _has_pillow():
        from PIL import Image, ImageOps  # type: ignore
        with Image.open(src) as im:
            ImageOps.exif_transpose(im).save(dst, "PNG")
    elif shutil.which("ffmpeg"):
        _run(["ffmpeg", "-y", "-hide_banner", "-v", "error", "-noautorotate", "-i", src,
              "-frames:v", "1", "-vf", _ORIENT_FILTERS[orientation], dst])
    else:
        return src  # nothing can rotate it; image_size needs ffprobe or Pillow anyway
    if not os.path.isfile(dst) or os.path.getsize(dst) == 0:
        raise VariantError(f"could not rotate {src} upright")
    return dst


def make_variants(src: str, out_dir: str, poster_key: str, encoder: Optional[str] = None) -> Dict[str, str]:
    """Encodes every variant of a local poster file. Returns {variant key: local path}."""
    encoder = encoder or pick_encoder()
    os.makedirs(out_dir, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="kahani-upright-")
    try:
        src = upright_source(src, tmp)
        sw = image_size(src)[0]
        out: Dict[str, str] = {}
        for tag, width, quality in VARIANTS:
            dst = os.path.join(out_dir, f"poster_{tag}.webp")
            encode_webp(src, dst, width, quality, encoder, src_width=sw)
            out[variant_key(poster_key, tag)] = dst
        return out
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def upload_variants(client, files: Dict[str, str]) -> None:
    for key, path in files.items():
        client.put(key, path, WEBP, IMMUTABLE)


# --------------------------------------------------------------------- R2 side --

def ensure_variants(client, key: str, existing: Optional[Set[str]] = None, dry_run: bool = False,
                    force: bool = False, encoder: Optional[str] = None) -> Dict[str, object]:
    """Makes the missing variants of one poster already in R2.
    `existing`: keys known to exist (from a listing); otherwise each variant is HEAD-checked."""
    if not is_original(key):
        raise VariantError(f"not a poster key: {key}")
    if force:
        missing = variant_keys(key)
    elif existing is not None:
        missing = [k for k in variant_keys(key) if k not in existing]
    else:
        missing = [k for k in variant_keys(key) if client.head(k) is None]
    if not missing:
        return {"key": key, "status": "ok"}
    if dry_run:
        return {"key": key, "status": "would_make", "variants": missing}
    work = tempfile.mkdtemp(prefix="kahani-variants-")
    try:
        src = os.path.join(work, "source" + os.path.splitext(key)[1])
        client.download(key, src, max_bytes=MAX_SOURCE_BYTES)
        files = make_variants(src, os.path.join(work, "out"), key, encoder)
        todo = {k: v for k, v in files.items() if k in missing}
        upload_variants(client, todo)
        return {"key": key, "status": "made", "variants": sorted(todo),
                "bytes": {k: os.path.getsize(v) for k, v in todo.items()}}
    finally:
        shutil.rmtree(work, ignore_errors=True)


# A network/R2/timeout error is retried by later sweeps after this backoff
# (15 min, 1 h, then every 6 h). A bad image (VariantError/ValueError) goes into
# `skip` instead and is not retried until the worker restarts.
TRANSIENT_BACKOFF_SEC: Tuple[int, ...] = (900, 3600, 6 * 3600)
# After this many network-type failures in one sweep, R2 is probably down: the
# sweep stops and the next one tries again, instead of failing every poster.
MAX_TRANSIENT_PER_SWEEP = 5


def is_permanent_failure(e: BaseException) -> bool:
    """True for a broken image (retrying cannot help); False for a network, R2 or
    timeout error, which a later sweep should retry."""
    if isinstance(e, (VariantError, ValueError)):  # ValueError: too big, bad ffprobe JSON
        return True
    return type(e).__module__.startswith("PIL")  # UnidentifiedImageError is an OSError subclass


def sweep(client, prefixes: Iterable[str] = POSTER_PREFIXES, dry_run: bool = False, force: bool = False,
          limit: Optional[int] = None, report: Callable[..., None] = log,
          skip: Optional[Set[str]] = None, retry: Optional[Dict[str, Tuple[int, float]]] = None,
          max_transient: Optional[int] = MAX_TRANSIENT_PER_SWEEP,
          clock: Callable[[], float] = time.monotonic) -> Dict[str, int]:
    """Backfill: lists every poster under `prefixes` and makes the variants it misses.
    One failing poster is reported and the others continue.

    A long-running caller passes the same `skip` set and `retry` dict every time:
    * `skip`: posters whose image is broken (encode failed). Not tried again.
    * `retry`: {poster key: (failures, retry at)} for network/R2/timeout errors.
      Such a poster is tried again once its backoff has passed, and leaves the dict
      when it succeeds. One blip never blocks a poster for good.
    A missing WebP encoder is raised (and marks nothing), so installing one fixes
    every poster on the next sweep, restart or not."""
    counts = {"posters": 0, "ok": 0, "made": 0, "would_make": 0, "failed": 0, "deferred": 0, "transient": 0}
    encoder: Optional[str] = None
    for prefix in prefixes:
        keys = {str(o["key"]) for o in client.list(prefix)}
        for key in sorted(k for k in keys if is_original(k)):
            counts["posters"] += 1
            if skip is not None and key in skip:
                counts["failed"] += 1
                continue
            if retry is not None and key in retry and clock() < retry[key][1]:
                counts["deferred"] += 1
                continue
            try:
                if encoder is None and not dry_run and (force or any(v not in keys for v in variant_keys(key))):
                    encoder = pick_encoder()
                res = ensure_variants(client, key, existing=keys, dry_run=dry_run, force=force, encoder=encoder)
            except Exception as e:  # noqa: BLE001 — one bad image must not stop the backfill
                counts["failed"] += 1
                report("poster variant failed", key=key, error=f"{type(e).__name__}: {e}"[:500])
                if isinstance(e, VariantError) and "No WebP encoder" in str(e):
                    raise  # not the poster's fault: mark nothing
                if is_permanent_failure(e):
                    if skip is not None:
                        skip.add(key)
                    if retry is not None:
                        retry.pop(key, None)
                    continue
                counts["transient"] += 1
                if retry is not None:
                    n = retry.get(key, (0, 0.0))[0] + 1
                    wait = TRANSIENT_BACKOFF_SEC[min(n, len(TRANSIENT_BACKOFF_SEC)) - 1]
                    retry[key] = (n, clock() + wait)
                if max_transient is not None and counts["transient"] >= max_transient:
                    report("poster variant sweep stopped early", transient=counts["transient"])
                    return counts
                continue
            if retry is not None:
                retry.pop(key, None)
            counts[str(res["status"])] += 1
            if res["status"] != "ok":
                report("poster " + str(res["status"]).replace("_", " "), **{k: v for k, v in res.items() if k != "status"})
            if limit is not None and counts["made"] >= limit:
                return counts
    return counts


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dry-run", action="store_true", help="only list what is missing; write nothing")
    p.add_argument("--prefix", action="append", help="limit to this prefix (repeatable), e.g. p/series/")
    p.add_argument("--key", action="append", help="one poster key (repeatable)")
    p.add_argument("--force", action="store_true", help="remake variants even if they exist")
    p.add_argument("--limit", type=int, help="stop after making this many posters' variants")
    p.add_argument("--local", help="local image: write the variants next to --out and exit (no R2)")
    p.add_argument("--out", help="output folder for --local (default: the image's folder)")
    a = p.parse_args()
    try:
        if a.local:
            stem = os.path.splitext(os.path.basename(a.local))[0]
            out = a.out or os.path.dirname(os.path.abspath(a.local))
            files = make_variants(a.local, out, f"p/local/x/{stem}.jpg")
            for k, path in files.items():
                final = os.path.join(out, os.path.basename(k))
                os.replace(path, final)
                print(f"{os.path.getsize(final):>9}  {final}")
            return
        from r2 import R2Client
        client = R2Client.from_env()
        if a.key:
            for key in a.key:
                log("poster", **ensure_variants(client, key, dry_run=a.dry_run, force=a.force))
            return
        counts = sweep(client, a.prefix or POSTER_PREFIXES, dry_run=a.dry_run, force=a.force, limit=a.limit)
        log("done" + (" (dry run)" if a.dry_run else ""), **counts)
        if counts["failed"]:
            sys.exit(1)
    except VariantError as e:
        sys.exit(f"Poster variants failed: {e}")


if __name__ == "__main__":
    main()
