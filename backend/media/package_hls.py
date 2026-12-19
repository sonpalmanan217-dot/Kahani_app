#!/usr/bin/env python3
"""Package one video into Kahani's encrypted HLS layout (+ poster + share clip).

Python 3.9+ standard library + the ffmpeg/ffprobe command-line tools.

  input.mp4 ──► v/<id>/<ver>/master.m3u8                   (episodes; shorts use s/)
                v/<id>/<ver>/720p/index.m3u8 + seg_00001.ts…  720x1280  ≤2.0 Mbps (listed first)
                v/<id>/<ver>/1080p/…                          1080x1920 ≤4.0 Mbps (only if the source
                                                               is at least 1080x1920: never upscaled)
                v/<id>/<ver>/480p/…                           480x854   ≤0.9 Mbps
                v/<id>/<ver>/360p/…                           360x640   ≤0.5 Mbps
                v/<id>/<ver>/240p/…                           240x426   ≤0.28 Mbps
                k/<id>/<ver>/key.bin                          16-byte AES-128 key (private)
                p/<episode|short>/<id>/<hash>.webp|.jpg       poster (public)
                p/<episode|short>/<id>/<hash>_w240.webp       card-size copy (WebP q70)
                p/<episode|short>/<id>/<hash>_w720.webp       full-screen copy (WebP q75); see poster_variants.py
                p/clip/<id>/<hash>.mp4                        15 s watermarked share clip (public)

Video is capped CRF (quality-based, with a peak cap), so quiet scenes use
fewer bits. Audio is AAC: 128 kbps on 1080p/720p, 96 on 480p, less below.
Episodes: the first two segments are 2 s (fast start), then 4 s.
Shorts: 2 s throughout. Keyframes are forced at the same times in every
rendition, so players can switch rung at any segment boundary.
Segments are AES-128 encrypted with a fresh random key per (id, ver).
Every run makes a NEW <ver>, so edge caches never mix old and new segments.
The key URI in the playlists is `/k/<id>/<ver>/key.bin` (root-relative to
MEDIA_BASE_URL); the Worker appends the viewer's token at play time.

Usage:
  python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --verify            # package locally, check decrypt
  python3 package_hls.py ep.mp4 --id x --verify --no-clip                     # see which rungs a source gets
  python3 package_hls.py ep.mp4 --id mahabharat-untold-02 --upload            # package + upload to R2 (R2_* env)
  python3 package_hls.py clip.mp4 --id sh-karna --kind short --upload --no-clip
  python3 package_hls.py ep.mp4 --id x --watermark "Kahani app · Code K482"

Prints a JSON manifest (media_path, media_ver, duration_sec, poster_key, clip_key…).
To re-package a LIVE episode/short from its original file (new ladder, same row),
use repackage.py: it packages, verifies, uploads and points the row at the new version.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, field
from typing import Dict, List, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import poster_variants  # noqa: E402

KEY_URI_PLACEHOLDER = "KEY_URI_PLACEHOLDER"
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,100}$")
VER_RE = re.compile(r"^[A-Za-z0-9._-]{1,40}$")
SEGMENT_SECONDS = 4      # episodes, after the short start segments
START_SEGMENT_SECONDS = 2
START_SEGMENTS = 2       # episodes: 2 s, 2 s, then 4 s
SHORT_SEGMENT_SECONDS = 2
CLIP_SECONDS = 15
# Master playlist order = this order, and it is deliberate:
# * iPhones (AVPlayer) always start on the FIRST variant and only then adapt.
#   480p first gave a fast start but a visibly soft first seconds on every
#   iPhone; 1080p first makes the first 2 s segment up to ~1.9 MB (slow on
#   weak 4G: with bufsize 2x maxrate a 2 s segment can burst to ~2x the cap).
#   720p first is the middle ground, and its VBV buffer is only 1x maxrate so
#   the first 2 s segment stays at most ~0.75 MB (illustrated art is usually
#   far below), i.e. ~0.5-1 s on 5-10 Mbps 4G, sharp on a phone; AVPlayer then
#   steps up to 1080p or down to 480p/360p/240p within a few segments.
# * Android (ExoPlayer, chunkless preparation since ffmpeg writes CODECS) picks
#   the start rung from its bandwidth estimate, not from this order.
# * The short 2 s start segments (keyframe_expr) keep that first fetch small.
# Rungs in OPTIONAL_RUNGS are only made when the source is big enough (never
# upscaled); the others are always made, so every version has the same base.
RENDITIONS = [
    # name, width, height, crf, maxrate kbps, bufsize kbps, audio kbps
    ("720p", 720, 1280, 22, 2000, 2000, 128),  # bufsize 1x: caps the first (start) fetch
    ("1080p", 1080, 1920, 21, 4000, 8000, 128),
    ("480p", 480, 854, 23, 900, 1800, 96),
    ("360p", 360, 640, 24, 500, 1000, 64),
    ("240p", 240, 426, 26, 280, 560, 48),
]
OPTIONAL_RUNGS = {"1080p"}
AUDIO_KBPS = 96          # share clip
# One-time offline encode, so a slower preset is worth it (~15-20% fewer bits
# than veryfast). KAHANI_X264_PRESET=veryfast for a quicker run.
# The 1080p rung has more pixels than the other four together, so a 1080x1920
# source takes ~2x the CPU of the old 480/720/360/240 ladder (measured; a
# faster preset on 1080p alone saved only ~3%, so every rung keeps this one).
X264_PRESET = "medium"

CONTENT_TYPES = {
    ".m3u8": "application/vnd.apple.mpegurl",
    ".ts": "video/mp2t",
    ".m4s": "video/iso.segment",
    ".mp4": "video/mp4",
    ".webp": "image/webp",
    ".jpg": "image/jpeg",
    ".bin": "application/octet-stream",
}
IMMUTABLE = "public, max-age=31536000, immutable"


class PackageError(RuntimeError):
    pass


@dataclass
class Package:
    kind: str
    id: str
    ver: str
    local_dir: str                      # contains master.m3u8, <rendition>/..., never the key
    key_file: str                       # local key, outside local_dir
    duration_sec: int
    duration_exact: float
    has_audio: bool
    media_prefix: str                   # v/<id>/<ver>/  or  s/<id>/<ver>/
    media_path: str                     # .../master.m3u8
    key_path: str                       # k/<id>/<ver>/key.bin
    poster_file: Optional[str] = None
    poster_key: Optional[str] = None
    poster_variants: Dict[str, str] = field(default_factory=dict)  # variant key -> local file
    clip_file: Optional[str] = None
    clip_key: Optional[str] = None
    renditions: List[str] = field(default_factory=list)

    def manifest(self) -> Dict[str, object]:
        d = asdict(self)
        d["media_ver"] = self.ver
        d["files"] = sum(len(fs) for _, _, fs in os.walk(self.local_dir))
        return d


# ------------------------------------------------------------------ helpers --

def need_tools() -> None:
    for t in ("ffmpeg", "ffprobe"):
        if not shutil.which(t):
            raise PackageError(f"{t} not found. Install it: macOS `brew install ffmpeg`, Ubuntu `sudo apt install ffmpeg`.")


def run(cmd: List[str], timeout: int = 3600) -> str:
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=timeout)
    if p.returncode != 0:
        tail = "\n".join(p.stderr.strip().splitlines()[-15:])
        raise PackageError(f"{os.path.basename(cmd[0])} failed ({p.returncode}):\n{tail}")
    return p.stdout


def probe(path: str) -> Dict[str, object]:
    out = run(["ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path])
    info = json.loads(out)
    streams = info.get("streams", [])
    video = next((s for s in streams if s.get("codec_type") == "video"), None)
    if not video:
        raise PackageError(f"{path}: no video stream")
    dur = float(info.get("format", {}).get("duration") or video.get("duration") or 0)
    if dur <= 0:
        raise PackageError(f"{path}: could not read duration")
    w, h = int(video.get("width") or 0), int(video.get("height") or 0)
    if _rotation(video) % 180 == 90:
        w, h = h, w  # phone recordings: stored landscape, shown (and encoded, ffmpeg autorotates) portrait
    return {
        "duration": dur,
        "has_audio": any(s.get("codec_type") == "audio" for s in streams),
        "width": w,
        "height": h,
    }


def _rotation(video: Dict[str, object]) -> int:
    """Display rotation in degrees (Display Matrix side data, or the older `rotate` tag)."""
    for sd in video.get("side_data_list") or []:  # type: ignore[union-attr]
        if isinstance(sd, dict) and "rotation" in sd:
            try:
                return int(float(sd["rotation"]))
            except (TypeError, ValueError):
                return 0
    try:
        return int((video.get("tags") or {}).get("rotate") or 0)  # type: ignore[union-attr]
    except (TypeError, ValueError):
        return 0


def ladder_for(width: int, height: int) -> List[tuple]:
    """RENDITIONS for a source of width x height (as displayed). An optional rung
    is dropped when fitting the source into it would scale the picture UP (a
    720x1280 source gets no 1080p; a 1080x1920 one does). Unknown size: no
    optional rungs."""
    def upscales(w: int, h: int) -> bool:
        return width <= 0 or height <= 0 or min(w / width, h / height) > 1.0
    return [r for r in RENDITIONS if r[0] not in OPTIONAL_RUNGS or not upscales(r[1], r[2])]


def encoders() -> str:
    try:
        return run(["ffmpeg", "-hide_banner", "-encoders"])
    except PackageError:
        return ""


def fit(w: int, h: int, sharp: bool = False) -> str:
    """Scale into WxH keeping aspect (letterbox), square pixels. sharp: lanczos
    instead of the default bicubic (crisper captions and thin borders when
    scaling down; a source already at WxH is passed through unscaled)."""
    flags = ":flags=lanczos" if sharp else ""
    return (f"scale={w}:{h}:force_original_aspect_ratio=decrease{flags},"
            f"pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:color=black,setsar=1")


def keyframe_expr(kind: str) -> str:
    """ffmpeg -force_key_frames expression. Each forced keyframe starts a new
    segment (hls_time is the short length), so this sets the segment plan."""
    if kind == "short":
        return f"expr:gte(t,n_forced*{SHORT_SEGMENT_SECONDS})"
    head = START_SEGMENT_SECONDS * START_SEGMENTS
    # n_forced counts keyframes already placed (the first is at t=0).
    return (f"expr:if(lt(t,{head}),gte(t,n_forced*{START_SEGMENT_SECONDS}),"
            f"gte(t,{head}+(n_forced-{START_SEGMENTS})*{SEGMENT_SECONDS}))")


def new_ver() -> str:
    return time.strftime("%y%m%d%H%M%S", time.gmtime()) + secrets.token_hex(2)


def short_hash(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()[:16]


# --------------------------------------------------------- watermark (5x7) --
# ffmpeg's drawtext filter is missing from many builds (e.g. Homebrew), so the
# watermark is rendered here with a tiny bitmap font into a PAM (RGBA) image
# and composited with the always-available `overlay` filter.

_FONT = {
    "A": "01110100011000111111100011000110001", "B": "11110100011000111110100011000111110",
    "C": "01110100011000010000100001000101110", "D": "11110100011000110001100011000111110",
    "E": "11111100001000011110100001000011111", "F": "11111100001000011110100001000010000",
    "G": "01110100011000010111100011000101111", "H": "10001100011000111111100011000110001",
    "I": "01110001000010000100001000010001110", "J": "00111000100001000010000101001001100",
    "K": "10001100101010011000101001001010001", "L": "10000100001000010000100001000011111",
    "M": "10001110111010110101100011000110001", "N": "10001100011100110101100111000110001",
    "O": "01110100011000110001100011000101110", "P": "11110100011000111110100001000010000",
    "Q": "01110100011000110001101011001001101", "R": "11110100011000111110101001001010001",
    "S": "01111100001000001110000010000111110", "T": "11111001000010000100001000010000100",
    "U": "10001100011000110001100011000101110", "V": "10001100011000110001100010101000100",
    "W": "10001100011000110101101011010101010", "X": "10001100010101000100010101000110001",
    "Y": "10001100010101000100001000010000100", "Z": "11111000010001000100010001000011111",
    "0": "01110100011001110101110011000101110", "1": "00100011000010000100001000010001110",
    "2": "01110100010000100010001000100011111", "3": "11111000100010000010000011000101110",
    "4": "00010001100101010010111110001000010", "5": "11111100001111000001000011000101110",
    "6": "00110010001000011110100011000101110", "7": "11111000010001000100010000100001000",
    "8": "01110100011000101110100011000101110", "9": "01110100011000101111000010001001100",
    ".": "00000000000000000000000000110001100", "/": "00001000010001000100010001000010000",
    ":": "00000011000110000000011000110000000", "-": "00000000000000011111000000000000000",
    "!": "00100001000010000100001000000000100", "·": "00000000000000001100011000000000000",
    "_": "00000000000000000000000000000011111", "+": "00000001000010011111001000010000000",
    " ": "0" * 35,
}


def render_watermark_pam(text: str, path: str, scale: int = 4) -> None:
    """Writes white text with a soft black shadow on transparent background (RGBA PAM)."""
    lines = [ln.upper() for ln in text.split("\n") if ln.strip()] or ["KAHANI"]
    cw, ch, gap = 6 * scale, 7 * scale, 3 * scale
    width = max(len(ln) for ln in lines) * cw + 2 * scale
    height = len(lines) * (ch + gap) + scale
    px = bytearray(width * height * 4)

    def plot(x0: int, y0: int, rgba) -> None:
        for y in range(y0, min(y0 + scale, height)):
            for x in range(x0, min(x0 + scale, width)):
                i = (y * width + x) * 4
                if px[i + 3] < rgba[3]:
                    px[i:i + 4] = bytes(rgba)

    for pass_, off, col in ((0, scale // 2 or 1, (0, 0, 0, 150)), (1, 0, (255, 255, 255, 225))):
        for li, ln in enumerate(lines):
            lx = (width - len(ln) * cw) // 2  # centre each line
            for ci, chr_ in enumerate(ln):
                g = _FONT.get(chr_, _FONT[" "])
                for r in range(7):
                    for c in range(5):
                        if g[r * 5 + c] == "1":
                            plot(lx + ci * cw + c * scale + off, li * (ch + gap) + r * scale + off, col)
    header = (f"P7\nWIDTH {width}\nHEIGHT {height}\nDEPTH 4\nMAXVAL 255\n"
              f"TUPLTYPE RGB_ALPHA\nENDHDR\n").encode()
    with open(path, "wb") as f:
        f.write(header + bytes(px))


# ---------------------------------------------------------------- packaging --

def package(src: str, item_id: str, kind: str = "episode", ver: Optional[str] = None,
            out_dir: Optional[str] = None, watermark: Optional[str] = "Kahani app",
            make_clip: bool = True, make_poster: bool = True, clip_start: float = 0.0) -> Package:
    need_tools()
    if kind not in ("episode", "short"):
        raise PackageError("kind must be 'episode' or 'short'")
    if not ID_RE.match(item_id):
        raise PackageError("id: letters, digits, - or _ only")
    ver = ver or new_ver()
    if not VER_RE.match(ver):
        raise PackageError("ver: letters, digits, . - _ (max 40)")
    if not os.path.isfile(src):
        raise PackageError(f"input not found: {src}")
    info = probe(src)
    duration = float(info["duration"])  # type: ignore[arg-type]
    has_audio = bool(info["has_audio"])
    ladder = ladder_for(int(info.get("width") or 0), int(info.get("height") or 0))  # type: ignore[call-overload]

    work = out_dir or tempfile.mkdtemp(prefix=f"kahani-{item_id}-")
    hls_dir = os.path.join(work, "hls")
    key_dir = os.path.join(work, "key")
    extra_dir = os.path.join(work, "extra")
    for d in (hls_dir, key_dir, extra_dir):
        os.makedirs(d, exist_ok=True)

    # 1) fresh AES-128 key (IV = segment sequence number, per HLS spec default)
    key_file = os.path.join(key_dir, "key.bin")
    with open(key_file, "wb") as f:
        f.write(secrets.token_bytes(16))
    os.chmod(key_file, 0o600)
    keyinfo = os.path.join(key_dir, "keyinfo.txt")
    with open(keyinfo, "w") as f:
        f.write(f"{KEY_URI_PLACEHOLDER}\n{key_file}\n")

    # 2) all renditions in one ffmpeg pass, keyframes aligned across them
    split = f"[0:v]split={len(ladder)}" + "".join(f"[s{i}]" for i in range(len(ladder)))
    chains = [f"[s{i}]{fit(w, h, sharp=True)}[v{i}]" for i, (_, w, h, *_r) in enumerate(ladder)]
    cmd = ["ffmpeg", "-y", "-hide_banner", "-v", "error", "-i", src,
           "-filter_complex", ";".join([split] + chains)]
    vsm = []
    for i, (name, _w, _h, crf, maxrate, buf, akbps) in enumerate(ladder):
        cmd += ["-map", f"[v{i}]"]
        if has_audio:
            cmd += ["-map", "0:a:0", f"-b:a:{i}", f"{akbps}k"]
        # capped CRF: quality target, peak limited by the VBV (maxrate/bufsize)
        cmd += [f"-crf:v:{i}", str(crf), f"-maxrate:v:{i}", f"{maxrate}k", f"-bufsize:v:{i}", f"{buf}k"]
        vsm.append(f"v:{i},a:{i},name:{name}" if has_audio else f"v:{i},name:{name}")
    preset = os.environ.get("KAHANI_X264_PRESET") or X264_PRESET
    cmd += ["-c:v", "libx264", "-preset", preset, "-profile:v", "main", "-pix_fmt", "yuv420p",
            "-sc_threshold", "0", "-force_key_frames", keyframe_expr(kind)]
    if has_audio:
        cmd += ["-c:a", "aac", "-ac", "2", "-ar", "48000"]
    # Segments are cut at each forced keyframe once hls_time has passed.
    cmd += ["-f", "hls", "-hls_time", str(START_SEGMENT_SECONDS if kind == "episode" else SHORT_SEGMENT_SECONDS),
            "-hls_playlist_type", "vod",
            "-hls_flags", "independent_segments", "-hls_key_info_file", keyinfo,
            "-start_number", "1",
            "-hls_segment_filename", os.path.join(hls_dir, "%v", "seg_%05d.ts"),
            "-master_pl_name", "master.m3u8", "-var_stream_map", " ".join(vsm),
            os.path.join(hls_dir, "%v", "index.m3u8")]
    run(cmd)

    prefix = "v" if kind == "episode" else "s"
    media_prefix = f"{prefix}/{item_id}/{ver}/"
    key_path = f"k/{item_id}/{ver}/key.bin"

    # 3) point EXT-X-KEY at the Worker's key route (token is appended at play time)
    names = [r[0] for r in ladder]
    for name in names:
        pl = os.path.join(hls_dir, name, "index.m3u8")
        with open(pl, encoding="utf-8") as f:
            text = f.read()
        if f'URI="{KEY_URI_PLACEHOLDER}"' not in text:
            raise PackageError(f"{name}: playlist is not encrypted (no EXT-X-KEY)")
        with open(pl, "w", encoding="utf-8") as f:
            f.write(text.replace(f'URI="{KEY_URI_PLACEHOLDER}"', f'URI="/{key_path}"'))
    master = os.path.join(hls_dir, "master.m3u8")
    if not os.path.isfile(master):
        raise PackageError("ffmpeg did not write master.m3u8")

    pkg = Package(kind=kind, id=item_id, ver=ver, local_dir=hls_dir, key_file=key_file,
                  duration_sec=int(round(duration)), duration_exact=duration, has_audio=has_audio,
                  media_prefix=media_prefix, media_path=media_prefix + "master.m3u8",
                  key_path=key_path, renditions=names)

    # 4) poster (webp when the ffmpeg build has libwebp, else jpg)
    if make_poster:
        webp = "libwebp" in encoders()
        ext = ".webp" if webp else ".jpg"
        poster = os.path.join(extra_dir, "poster" + ext)
        at = min(1.0, duration / 3)
        pc = ["ffmpeg", "-y", "-hide_banner", "-v", "error", "-ss", f"{at:.3f}", "-i", src,
              "-frames:v", "1", "-vf", fit(720, 1280)]
        pc += ["-c:v", "libwebp", "-quality", "82"] if webp else ["-q:v", "3"]
        run(pc + [poster])
        pkg.poster_file = poster
        pkg.poster_key = f"p/{kind}/{item_id}/{short_hash(poster)}{ext}"
        # _w240 / _w720 WebP next to it (the app loads these, not the original).
        # Best effort: no WebP encoder, an encoder timeout or any other variant
        # error never fails packaging; poster_variants.py's sweep backfills later.
        try:
            pkg.poster_variants = poster_variants.make_variants(
                poster, os.path.join(extra_dir, "variants"), pkg.poster_key)
        except Exception as e:  # noqa: BLE001 — variants are best effort
            print(f"warning: poster variants skipped: {e}", file=sys.stderr)

    # 5) 15 s share clip with burned-in watermark (episodes)
    if make_clip:
        clip = os.path.join(extra_dir, "clip.mp4")
        start = max(0.0, min(clip_start, max(0.0, duration - 1)))
        length = min(CLIP_SECONDS, duration - start)
        cc = ["ffmpeg", "-y", "-hide_banner", "-v", "error", "-ss", f"{start:.3f}", "-t", f"{length:.3f}", "-i", src]
        if watermark:
            wm = os.path.join(extra_dir, "watermark.pam")
            render_watermark_pam(watermark, wm, scale=4)
            cc += ["-i", wm, "-filter_complex",
                   f"[0:v]{fit(720, 1280)}[b];[b][1:v]overlay=(W-w)/2:H-h-160:format=auto,format=yuv420p[v]",
                   "-map", "[v]"]
        else:
            cc += ["-vf", fit(720, 1280) + ",format=yuv420p", "-map", "0:v:0"]
        if has_audio:
            cc += ["-map", "0:a:0", "-c:a", "aac", "-b:a", f"{AUDIO_KBPS}k"]
        cc += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "24", "-movflags", "+faststart", clip]
        run(cc)
        pkg.clip_file = clip
        pkg.clip_key = f"p/clip/{item_id}/{short_hash(clip)}.mp4"
    return pkg


# -------------------------------------------------------------- verification --

def verify(pkg: Package) -> Dict[str, object]:
    """Decodes every rendition end-to-end with the key (must succeed) and checks
    that a raw segment is NOT decodable without it."""
    report: Dict[str, object] = {"renditions": {}}
    for name in pkg.renditions:
        d = os.path.join(pkg.local_dir, name)
        with open(os.path.join(d, "index.m3u8"), encoding="utf-8") as f:
            text = f.read()
        local = os.path.join(d, ".verify.m3u8")
        with open(local, "w", encoding="utf-8") as f:
            f.write(text.replace(f'URI="/{pkg.key_path}"', f'URI="{pkg.key_file}"'))
        try:
            base = ["-allowed_extensions", "ALL", "-protocol_whitelist", "file,crypto,data"]
            out = run(["ffprobe", "-v", "error"] + base + ["-print_format", "json", "-show_streams",
                                                          "-show_format", local])
            info = json.loads(out)
            vids = [s for s in info.get("streams", []) if s.get("codec_type") == "video"]
            if not vids or vids[0].get("codec_name") != "h264":
                raise PackageError(f"{name}: decrypted stream has no h264 video")
            # full decode: any corrupt/undecryptable packet makes ffmpeg print errors
            p = subprocess.run(["ffmpeg", "-v", "error"] + base + ["-i", local, "-f", "null", "-"],
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            if p.returncode != 0 or p.stderr.strip():
                raise PackageError(f"{name}: decode errors:\n{p.stderr[-800:]}")
            report["renditions"][name] = {  # type: ignore[index]
                "width": vids[0].get("width"), "height": vids[0].get("height"),
                "duration": float(info.get("format", {}).get("duration") or 0),
                "segments": text.count("#EXTINF"),
            }
        finally:
            os.remove(local)
        seg = os.path.join(d, "seg_00001.ts")
        p = subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-print_format", "json", seg],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        streams = json.loads(p.stdout or "{}").get("streams", []) if p.returncode == 0 else []
        if any(s.get("codec_type") == "video" and s.get("width") for s in streams):
            raise PackageError(f"{name}: segment readable WITHOUT key — encryption missing")
    report["encrypted_segments_unreadable_without_key"] = True
    return report


# ------------------------------------------------------------------- upload --

def upload(pkg: Package, client=None, workers: int = 8) -> None:
    """Uploads segments + key first, playlists last (players never see a
    playlist whose segments are missing), then poster/clip."""
    if client is None:
        from r2 import R2Client
        client = R2Client.from_env()
    seg_jobs, pl_jobs = [], []
    for root, _dirs, files in os.walk(pkg.local_dir):
        for fn in files:
            if fn.startswith("."):
                continue
            full = os.path.join(root, fn)
            rel = os.path.relpath(full, pkg.local_dir).replace(os.sep, "/")
            ext = os.path.splitext(fn)[1].lower()
            job = (pkg.media_prefix + rel, full, CONTENT_TYPES.get(ext, "application/octet-stream"))
            (pl_jobs if ext == ".m3u8" else seg_jobs).append(job)

    def put(job):
        key, path, ctype = job
        client.put(key, path, ctype, IMMUTABLE)

    client.put(pkg.key_path, pkg.key_file, "application/octet-stream", "private, no-store")
    with ThreadPoolExecutor(max_workers=workers) as ex:
        list(ex.map(put, seg_jobs))
    # media playlists before master
    for job in sorted(pl_jobs, key=lambda j: j[0].endswith("master.m3u8")):
        put(job)
    if pkg.poster_file and pkg.poster_key:
        # variants first: once poster_url points at the poster, its variants exist
        for vkey, vfile in pkg.poster_variants.items():
            put((vkey, vfile, poster_variants.WEBP))
        put((pkg.poster_key, pkg.poster_file, CONTENT_TYPES[os.path.splitext(pkg.poster_file)[1]]))
    if pkg.clip_file and pkg.clip_key:
        put((pkg.clip_key, pkg.clip_file, "video/mp4"))


def cleanup(pkg: Package) -> None:
    work = os.path.dirname(pkg.local_dir)
    if os.path.basename(pkg.local_dir) == "hls" and os.path.isdir(work):
        shutil.rmtree(work, ignore_errors=True)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("input", help="source video (mp4/mov, any size; 9:16 recommended)")
    p.add_argument("--id", required=True, help="episode or short id (as in Supabase)")
    p.add_argument("--kind", choices=["episode", "short"], default="episode")
    p.add_argument("--ver", help="version folder (default: new timestamp+random)")
    p.add_argument("--out", help="working folder (default: temp)")
    p.add_argument("--watermark", default="Kahani app", help="text burned into the share clip ('\\n' = new line)")
    p.add_argument("--clip-start", type=float, default=0.0, help="share clip start second")
    p.add_argument("--no-clip", action="store_true", help="skip the 15 s share clip")
    p.add_argument("--verify", action="store_true", help="decode the encrypted HLS with the key to prove it plays")
    p.add_argument("--upload", action="store_true", help="upload to R2 (needs R2_* env)")
    p.add_argument("--keep", action="store_true", help="keep the working folder after --upload")
    a = p.parse_args()
    try:
        pkg = package(a.input, a.id, a.kind, a.ver, a.out, a.watermark.replace("\\n", "\n"),
                      make_clip=not a.no_clip, clip_start=a.clip_start)
        result = pkg.manifest()
        if a.verify:
            result["verify"] = verify(pkg)
        if a.upload:
            upload(pkg)
            result["uploaded"] = True
            if not a.keep and not a.out:
                cleanup(pkg)
                result["local_dir"] = None
    except PackageError as e:
        sys.exit(f"Packaging failed: {e}")
    result.pop("key_file", None)  # never print key locations in logs
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
