#!/usr/bin/env python3
"""Packaging worker for admin-panel uploads (media_jobs queue).

Flow: admin panel uploads raw video to R2 `incoming/<uuid>.mp4` (presigned PUT)
and inserts a `media_jobs` row (status 'queued'). This worker:

  0. re-queues jobs stuck in 'processing' (worker killed mid-job) for more than
     STALE_AFTER_SEC (1 h); after MAX_ATTEMPTS (3) they are marked 'failed'
  1. claims the oldest queued job atomically with the claim_media_job() RPC
     (sets status 'processing', started_at, attempts, worker)
  2. downloads incoming/<...> from R2
  3. package_hls.package(): AES-128 HLS (720p first, 1080p from a ≥1080x1920 source,
     480p/360p/240p) + poster + share clip
  4. uploads to R2 (segments + key first, playlists last; the poster's
     _w240/_w720 WebP variants before the poster)
  5. updates the episode/short row: media_path, media_ver, duration_sec,
     poster_url / clip_url (only if empty, admin uploads win); an admin
     poster that is kept gets its WebP variants made here if it lacks them
  6. marks the job 'done' (or 'failed' + error), deletes the raw upload
  7. calls the `publish-catalog` Edge Function

Runs anywhere with Python 3.9+ and ffmpeg. It needs the Supabase secret key and R2 keys, so keep it
off any machine where an AI agent runs (agents use backend/hermes/kahani.py and a kh_ key).

Environment:
  SUPABASE_URL, SUPABASE_SECRET_KEY (sb_secret_...; legacy: SUPABASE_SERVICE_ROLE_KEY)  (see supabase_rest.py)
  R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET   (see r2.py)
  MEDIA_BASE_URL                              e.g. https://media.example.com (for poster/clip URLs)
  PUBLISH_CATALOG_URL                         optional override
  PACKAGER_MAX_INPUT_MB                       largest raw upload accepted (default 4096)
  PACKAGER_MAX_INPUT_SEC                      longest raw video accepted (default 900 = 15 min)

Usage:
  python3 package_incoming.py              # loop forever (poll every 15 s)
  python3 package_incoming.py --once       # process at most one job, then exit (cron)
  python3 package_incoming.py --interval 30 --keep-incoming
  python3 package_incoming.py --once --sweep-variants   # cron: also make missing poster variants

While idle, the loop also runs the poster_variants.py sweep every
--variants-every seconds (default 900; 0 = off), so posters uploaded straight
from the admin panel or Hermes get their _w240/_w720 WebP copies too.
"""

from __future__ import annotations

import argparse
import datetime as _dt
import json
import os
import shutil
import socket
import signal
import sys
import tempfile
import time
import traceback
from typing import Any, Callable, Dict, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import package_hls  # noqa: E402
import poster_variants  # noqa: E402
from r2 import R2Client  # noqa: E402
from supabase_rest import Supabase, eq  # noqa: E402

TABLE = {"episode": "episodes", "short": "shorts"}
STALE_AFTER_SEC = 3600
VARIANTS_EVERY_SEC = 900
_variant_failures: set = set()  # posters whose image is broken: not retried until restart
_variant_retry: dict = {}  # poster -> (failures, retry at) after a network/R2 error: retried with backoff
MAX_ATTEMPTS = 3
MAX_INPUT_MB = 4096
MAX_INPUT_SEC = 900
_stop = False


def _utcnow() -> _dt.datetime:
    return _dt.datetime.now(_dt.timezone.utc)


def _iso(t: _dt.datetime) -> str:
    return t.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def _parse_ts(v: Any) -> Optional[_dt.datetime]:
    if not isinstance(v, str) or not v:
        return None
    try:
        t = _dt.datetime.fromisoformat(v.replace("Z", "+00:00"))
    except ValueError:
        return None
    return t if t.tzinfo else t.replace(tzinfo=_dt.timezone.utc)


def _limit(name: str, default: float) -> float:
    try:
        v = float(os.environ.get(name, "") or default)
    except ValueError:
        return default
    return v if v > 0 else default


def _reject(r2: R2Client, incoming: str, reason: str) -> None:
    """An oversized or overlong upload is deleted, never retried or encoded."""
    try:
        r2.delete(incoming)
    except Exception as e:  # noqa: BLE001 — the incoming/ lifecycle rule removes it later
        log("could not delete rejected upload", key=incoming, error=str(e))
    raise ValueError(reason)


def worker_name() -> str:
    return f"packager@{socket.gethostname()}"[:60]


def log(msg: str, **kv: Any) -> None:
    print(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "msg": msg, **kv},
                     ensure_ascii=False), flush=True)


def requeue_stale(sb: Supabase, now: Optional[_dt.datetime] = None,
                  stale_after: int = STALE_AFTER_SEC, max_attempts: int = MAX_ATTEMPTS) -> int:
    """Jobs left in 'processing' by a crashed/killed worker go back to the queue
    (or to 'failed' after max_attempts), so the admin upload box is not blocked."""
    now = now or _utcnow()
    cutoff = now - _dt.timedelta(seconds=stale_after)
    n = 0
    for j in sb.select("media_jobs", "status=eq.processing&select=id,attempts,started_at,updated_at&limit=50"):
        started = _parse_ts(j.get("started_at")) or _parse_ts(j.get("updated_at"))
        if started is None or started > cutoff:
            continue
        if int(j.get("attempts") or 0) >= max_attempts:
            values = {"status": "failed", "error": f"packager stopped {max_attempts} times (timeout)",
                      "finished_at": _iso(now)}
        else:
            values = {"status": "queued", "error": "re-queued: packager stopped mid-job"}
        # status=eq.processing guard: a worker that is still alive and finishes wins.
        if sb.patch("media_jobs", f"id={eq(j['id'])}&status=eq.processing", values, returning=True):
            n += 1
            log("stale job " + values["status"], job=j["id"], attempts=j.get("attempts"))
    return n


def claim_next(sb: Supabase, job_id: Optional[str] = None) -> Optional[Dict[str, Any]]:
    if not job_id:
        rows = sb.rpc("claim_media_job", {"p_worker": worker_name()}) or []
        return rows[0] if rows else None
    # One specific job (--job-id): same fields as claim_media_job().
    for cand in sb.select("media_jobs", f"id={eq(job_id)}&status=eq.queued&select=id,attempts"):
        rows = sb.patch("media_jobs", f"id={eq(cand['id'])}&status=eq.queued",
                        {"status": "processing", "error": None, "started_at": _iso(_utcnow()),
                         "attempts": int(cand.get("attempts") or 0) + 1, "worker": worker_name()},
                        returning=True)
        if rows:  # we won the race
            return rows[0]
    return None


def process_job(job: Dict[str, Any], sb: Supabase, r2: R2Client, media_base: str,
                keep_incoming: bool = False, packager: Callable[..., package_hls.Package] = package_hls.package,
                ) -> Dict[str, Any]:
    kind = job.get("kind")
    target = str(job.get("target_id") or "")
    incoming = str(job.get("incoming_key") or "")
    if kind not in TABLE:
        raise ValueError(f"unknown kind {kind!r}")
    if not incoming.startswith("incoming/") or ".." in incoming:
        raise ValueError("incoming_key must be under incoming/")
    table = TABLE[kind]
    rows = sb.select(table, f"id={eq(target)}&select=*")
    if not rows:
        raise ValueError(f"{table} row '{target}' not found")
    row = rows[0]
    if job.get("draft_only") and row.get("status") != "pending_review":
        raise ValueError("Agent upload requires a pending draft")

    # Bound what any upload (an agent's included) can cost in disk and encoding time.
    max_bytes = int(_limit("PACKAGER_MAX_INPUT_MB", MAX_INPUT_MB) * 1024 * 1024)
    max_sec = _limit("PACKAGER_MAX_INPUT_SEC", MAX_INPUT_SEC)
    head = r2.head(incoming)
    size = int((head or {}).get("content-length") or 0)
    if size > max_bytes:
        _reject(r2, incoming, f"Upload is {size // 1048576} MB; the limit is {max_bytes // 1048576} MB")

    work = tempfile.mkdtemp(prefix="kahani-job-")
    try:
        src = os.path.join(work, "source" + (os.path.splitext(incoming)[1] or ".mp4"))
        try:
            r2.download(incoming, src, max_bytes=max_bytes)
        except ValueError:
            _reject(r2, incoming, f"Upload is larger than {max_bytes // 1048576} MB")
        duration = float(package_hls.probe(src)["duration"])
        if duration > max_sec:
            _reject(r2, incoming, f"Video is {duration:.0f} s; the limit is {max_sec:.0f} s")
        code = row.get("app_code") or ""
        wm = "Kahani app" + (f"\nCode {code}" if code else "")
        pkg = packager(src, target, kind, out_dir=os.path.join(work, "pkg"), watermark=wm,
                       make_clip=(kind == "episode"))
        package_hls.upload(pkg, r2)

        base = media_base.rstrip("/")
        update: Dict[str, Any] = {"media_path": pkg.media_path, "media_ver": pkg.ver,
                                  "duration_sec": pkg.duration_sec}
        if pkg.poster_key and not (row.get("poster_url") or "").strip():
            update["poster_url"] = f"{base}/{pkg.poster_key}"
        if kind == "episode" and pkg.clip_key and "clip_url" in row and not (row.get("clip_url") or "").strip():
            update["clip_url"] = f"{base}/{pkg.clip_key}"
        # Review may have finished while encoding. A draft-only job must
        # never swap out the video on a published or rejected row.
        if job.get("draft_only"):
            if not sb.patch(table, f"id={eq(target)}&status=eq.pending_review", update, returning=True):
                raise ValueError("Draft status changed during packaging")
        else:
            sb.patch(table, f"id={eq(target)}", update)
        kept_poster = (row.get("poster_url") or "").strip()
        if "poster_url" not in update and kept_poster.startswith(base + "/"):
            ensure_poster_variants(r2, kept_poster[len(base) + 1:].split("?", 1)[0])
        if not keep_incoming:
            r2.delete(incoming)
        return {"media_path": pkg.media_path, "media_ver": pkg.ver, "duration_sec": pkg.duration_sec}
    finally:
        shutil.rmtree(work, ignore_errors=True)


def ensure_poster_variants(r2: R2Client, key: str) -> None:
    """Best effort: the app falls back to the original, and the sweep retries later."""
    if not poster_variants.is_original(key):
        return
    try:
        res = poster_variants.ensure_variants(r2, key)
        if res["status"] != "ok":
            log("poster variants " + str(res["status"]), key=key)
    except Exception as e:  # noqa: BLE001
        log("poster variants failed", key=key, error=f"{type(e).__name__}: {e}"[:500])


def sweep_variants(r2: R2Client) -> None:
    try:
        before = len(_variant_failures)
        counts = poster_variants.sweep(r2, report=log, skip=_variant_failures, retry=_variant_retry)
        if counts["made"] or counts["transient"] or len(_variant_failures) > before:
            log("poster variant sweep", **counts)
    except Exception as e:  # noqa: BLE001 — never stops packaging
        log("poster variant sweep failed", error=f"{type(e).__name__}: {e}"[:500])


def process_once(sb: Supabase, r2: R2Client, media_base: str, keep_incoming: bool = False,
                 job_id: Optional[str] = None, publish: bool = True, **kw: Any) -> Optional[Dict[str, Any]]:
    try:
        requeue_stale(sb)
    except Exception as e:  # noqa: BLE001 — housekeeping must not stop packaging
        log("requeue check failed", error=str(e))
    job = claim_next(sb, job_id)
    if not job:
        return None
    log("job claimed", job=job["id"], kind=job.get("kind"), target=job.get("target_id"))
    try:
        result = process_job(job, sb, r2, media_base, keep_incoming, **kw)
    except Exception as e:  # noqa: BLE001 — every failure must land on the job row
        err = f"{type(e).__name__}: {e}"[:1000]
        log("job failed", job=job["id"], error=err)
        traceback.print_exc(file=sys.stderr)
        try:
            sb.patch("media_jobs", f"id={eq(job['id'])}",
                     {"status": "failed", "error": err, "finished_at": _iso(_utcnow())})
        except Exception as e2:  # noqa: BLE001
            log("could not mark job failed", job=job["id"], error=str(e2))
        return {"id": job["id"], "status": "failed", "error": err}
    sb.patch("media_jobs", f"id={eq(job['id'])}",
             {"status": "done", "error": None, "progress": 100, "finished_at": _iso(_utcnow())})
    log("job done", job=job["id"], **result)
    if publish:
        try:
            sb.publish_catalog()
            log("catalog published")
        except Exception as e:  # noqa: BLE001 — packaging succeeded; catalog can be republished
            log("publish-catalog failed (use 'Publish catalog now' in admin)", error=str(e))
    return {"id": job["id"], "status": "done", **result}


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--once", action="store_true", help="process at most one job and exit")
    p.add_argument("--job-id", help="process this queued job only")
    p.add_argument("--interval", type=int, default=15, help="seconds between polls when idle")
    p.add_argument("--keep-incoming", action="store_true", help="do not delete the raw upload after success")
    p.add_argument("--variants-every", type=int, default=VARIANTS_EVERY_SEC,
                   help="seconds between poster variant sweeps while looping (0 = off)")
    p.add_argument("--sweep-variants", action="store_true", help="with --once: also run the poster variant sweep")
    a = p.parse_args()

    media_base = os.environ.get("MEDIA_BASE_URL", "").strip()
    if not media_base.startswith("https://") and not media_base.startswith("http://"):
        sys.exit("Missing environment variable MEDIA_BASE_URL (e.g. https://media.example.com)")
    package_hls.need_tools()
    sb, r2 = Supabase.from_env(), R2Client.from_env()

    def stop(*_a: Any) -> None:
        global _stop
        _stop = True
        log("stopping after current job")

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    if a.once or a.job_id:
        res = process_once(sb, r2, media_base, a.keep_incoming, a.job_id)
        log("no queued job" if res is None else "finished", **(res or {}))
        if a.sweep_variants:
            sweep_variants(r2)
        sys.exit(1 if res and res.get("status") == "failed" else 0)

    log("worker started", interval=a.interval)
    last_sweep: Optional[float] = None  # first idle poll sweeps
    while not _stop:
        try:
            res = process_once(sb, r2, media_base, a.keep_incoming)
        except Exception as e:  # noqa: BLE001 — network blips must not kill the loop
            log("poll error", error=str(e))
            res = None
        if res is None and a.variants_every > 0 and (
                last_sweep is None or time.monotonic() - last_sweep >= a.variants_every):
            last_sweep = time.monotonic()
            sweep_variants(r2)
        if res is None:
            for _ in range(a.interval):
                if _stop:
                    break
                time.sleep(1)


if __name__ == "__main__":
    main()
