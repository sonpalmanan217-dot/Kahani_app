"""End-to-end packaging tests (need ffmpeg/ffprobe; skipped otherwise):

* package_hls on a generated clip -> encrypted HLS that decodes only with the key
* package_incoming: media_jobs row -> R2 (fake S3) -> row updated -> catalog published

Run:  python3 -m unittest discover -s backend/media/tests -v
"""

import http.server
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import package_hls  # noqa: E402
import package_incoming  # noqa: E402
import r2  # noqa: E402
import repackage  # noqa: E402
from supabase_rest import Supabase  # noqa: E402
from test_r2 import FAKE_AK, FAKE_SK, FakeS3  # noqa: E402

HAVE_FFMPEG = bool(shutil.which("ffmpeg") and shutil.which("ffprobe"))


def make_sample(path: str, seconds: int = 6, audio: bool = True, size: str = "360x640") -> None:
    cmd = ["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"testsrc2=size={size}:rate=25:duration={seconds}"]
    if audio:
        cmd += ["-f", "lavfi", "-i", f"sine=frequency=330:sample_rate=48000:duration={seconds}"]
    cmd += ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p"]
    if audio:
        cmd += ["-c:a", "aac", "-shortest"]
    subprocess.run(cmd + [path], check=True)


SECRET_KEY = "sb_secret_test-packager-key"


class FakeSupabase(http.server.BaseHTTPRequestHandler):
    """Like the Supabase gateway with new API keys: the sb_secret_ key is accepted
    in `apikey` only; any Authorization header with it is an error."""
    tables: dict = {}
    calls: list = []
    authorization_headers: list = []

    def log_message(self, *a):
        pass

    def _auth_ok(self):
        auth = self.headers.get("Authorization")
        if auth is not None:
            self.authorization_headers.append(auth)
        return self.headers.get("apikey") == SECRET_KEY and auth is None

    def _send(self, code, obj=None):
        body = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _match(self):
        u = urllib.parse.urlsplit(self.path)
        table = u.path.rsplit("/", 1)[1]
        filters, limit = [], None
        for k, v in urllib.parse.parse_qsl(u.query):
            if v.startswith("eq."):
                filters.append((k, v[3:]))
            elif k == "limit":
                limit = int(v)
        rows = [r for r in self.tables.get(table, []) if all(str(r.get(k)) == v for k, v in filters)]
        return table, rows[:limit] if limit else rows

    def do_GET(self):
        if not self._auth_ok():
            return self._send(401, {"message": "no"})
        _t, rows = self._match()
        self._send(200, rows)

    def do_PATCH(self):
        if not self._auth_ok():
            return self._send(401, {"message": "no"})
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        _t, rows = self._match()
        for r in rows:
            r.update(body)
        self.calls.append(("PATCH", self.path, body))
        if "return=representation" in (self.headers.get("Prefer") or ""):
            return self._send(200, rows)
        self._send(204)

    def do_POST(self):
        if not self._auth_ok():
            return self._send(401, {"message": "no"})
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n)) if n else None
        self.calls.append(("POST", self.path, body))
        if self.path.endswith("/rest/v1/rpc/claim_media_job"):
            queued = sorted((r for r in self.tables.get("media_jobs", []) if r.get("status") == "queued"),
                            key=lambda r: str(r.get("created_at")))
            if not queued:
                return self._send(200, [])
            j = queued[0]
            j.update({"status": "processing", "started_at": "2026-12-01T00:00:01Z",
                      "attempts": int(j.get("attempts") or 0) + 1, "worker": (body or {}).get("p_worker")})
            return self._send(200, [j])
        if "/rest/v1/" in self.path:  # upsert on id
            table = urllib.parse.urlsplit(self.path).path.rsplit("/", 1)[1]
            rows = self.tables.setdefault(table, [])
            cur = next((r for r in rows if r.get("id") == body["id"]), None)
            if cur:
                cur.update(body)
            else:
                rows.append(dict(body))
            return self._send(201)
        self._send(200, {"ok": True, "version": 2})


def extinf(playlist: str) -> list:
    return [round(float(ln.split(":", 1)[1].rstrip(","))) for ln in playlist.splitlines()
            if ln.startswith("#EXTINF:")]


def stream_infs(master: str) -> list:
    """[(uri, resolution, bandwidth)] in playlist order."""
    out, lines = [], [ln.strip() for ln in master.splitlines()]
    for i, ln in enumerate(lines):
        if ln.startswith("#EXT-X-STREAM-INF:"):
            uri = next(x for x in lines[i + 1:] if x and not x.startswith("#"))
            res = ln.split("RESOLUTION=", 1)[1].split(",", 1)[0]
            bw = int(ln.split("BANDWIDTH=", 1)[1].split(",", 1)[0])
            out.append((uri, res, bw))
    return out


class EncodeSettings(unittest.TestCase):
    """The ffmpeg command itself (no ffmpeg needed)."""

    def capture(self, kind="episode", has_audio=True, size=(1080, 1920)):
        cmds = []

        def fake_run(cmd, timeout=3600):
            cmds.append(cmd)
            raise package_hls.PackageError("stop")

        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            open(src, "wb").close()
            orig = (package_hls.run, package_hls.probe, package_hls.need_tools)
            package_hls.run = fake_run
            package_hls.probe = lambda _p: {"duration": 60.0, "has_audio": has_audio,
                                            "width": size[0], "height": size[1]}
            package_hls.need_tools = lambda: None
            try:
                with self.assertRaises(package_hls.PackageError):
                    package_hls.package(src, "x", kind, ver="v1", out_dir=os.path.join(d, "o"))
            finally:
                package_hls.run, package_hls.probe, package_hls.need_tools = orig
        return cmds[0]

    def test_capped_crf_per_rung_audio(self):
        cmd = self.capture()
        self.assertFalse(any(a.startswith("-b:v") for a in cmd), "no fixed video bitrate")
        for i, (_n, _w, _h, crf, maxrate, buf, akbps) in enumerate(package_hls.RENDITIONS):
            self.assertEqual(cmd[cmd.index(f"-crf:v:{i}") + 1], str(crf))
            self.assertEqual(cmd[cmd.index(f"-maxrate:v:{i}") + 1], f"{maxrate}k")
            self.assertEqual(cmd[cmd.index(f"-bufsize:v:{i}") + 1], f"{buf}k")
            self.assertEqual(cmd[cmd.index(f"-b:a:{i}") + 1], f"{akbps}k")
        vsm = cmd[cmd.index("-var_stream_map") + 1]
        self.assertEqual(vsm, "v:0,a:0,name:720p v:1,a:1,name:1080p v:2,a:2,name:480p "
                              "v:3,a:3,name:360p v:4,a:4,name:240p")
        self.assertEqual(cmd[cmd.index("-hls_time") + 1], "2")
        self.assertNotIn("-b:a:0", self.capture(has_audio=False))
        self.assertIn("scale=1080:1920:force_original_aspect_ratio=decrease:flags=lanczos",
                      cmd[cmd.index("-filter_complex") + 1])

    def test_no_1080p_for_a_720p_source(self):
        cmd = self.capture(size=(720, 1280))
        vsm = cmd[cmd.index("-var_stream_map") + 1]
        self.assertEqual(vsm, "v:0,a:0,name:720p v:1,a:1,name:480p v:2,a:2,name:360p v:3,a:3,name:240p")
        self.assertNotIn("-crf:v:4", cmd)
        self.assertNotIn("1080:1920", cmd[cmd.index("-filter_complex") + 1])

    def test_ladder_never_upscales_to_1080p(self):
        names = lambda w, h: [r[0] for r in package_hls.ladder_for(w, h)]  # noqa: E731
        base = ["720p", "480p", "360p", "240p"]
        self.assertEqual(names(1080, 1920), ["720p", "1080p", "480p", "360p", "240p"])
        self.assertEqual(names(2160, 3840), ["720p", "1080p", "480p", "360p", "240p"])
        self.assertEqual(names(720, 1280), base)
        self.assertEqual(names(1072, 1906), base)        # just under: would upscale slightly
        self.assertEqual(names(1080, 1350), names(1080, 1920))  # 4:5, full width: not upscaled
        self.assertEqual(names(1920, 1080), names(1080, 1920))  # landscape: shrunk to fit, not upscaled
        self.assertEqual(names(0, 0), base)               # unknown size: no optional rung
        self.assertEqual(names(360, 640), base)           # base rungs are always made

    def test_probe_uses_displayed_size_of_rotated_video(self):
        def fake(rotation):
            def run(cmd, timeout=3600):
                v = {"codec_type": "video", "width": 1920, "height": 1080}
                if rotation is not None:
                    v["side_data_list"] = [{"side_data_type": "Display Matrix", "rotation": rotation}]
                return json.dumps({"streams": [v], "format": {"duration": "3.0"}})
            return run
        for rotation, size in ((-90, (1080, 1920)), (90, (1080, 1920)), (180, (1920, 1080)), (None, (1920, 1080))):
            with mock.patch.object(package_hls, "run", fake(rotation)):
                info = package_hls.probe("x.mp4")
            self.assertEqual((info["width"], info["height"]), size, rotation)

    def test_ladder_quality_and_order(self):
        r = {n: (w, h, crf, mx, b, a) for n, w, h, crf, mx, b, a in package_hls.RENDITIONS}
        peak = {n: v[3] + v[5] for n, v in r.items()}
        self.assertLessEqual(peak["240p"], 400)
        self.assertLessEqual(peak["360p"], 700)
        self.assertEqual(r["1080p"][:2], (1080, 1920))
        for n, (_w, _h, _crf, mx, b, a) in r.items():
            if n == "720p":
                self.assertEqual(b, mx, n)          # start rung: 1x buffer caps the first fetch
            else:
                self.assertEqual(b, 2 * mx, n)      # bufsize = 2x maxrate
        self.assertEqual(r["720p"][3], 2000)
        for n in ("1080p", "720p"):
            self.assertEqual(r[n][5], 128, n)       # AAC 128k on the HD rungs
        self.assertLess(r["1080p"][2], r["720p"][2])
        self.assertLessEqual(r["720p"][2], r["480p"][2])
        # iPhones start on the first entry: 720p (not the soft 480p, not the heavy 1080p)
        self.assertEqual([x[0] for x in package_hls.RENDITIONS], ["720p", "1080p", "480p", "360p", "240p"])
        self.assertEqual(package_hls.OPTIONAL_RUNGS, {"1080p"})

    def test_keyframe_plan(self):
        self.assertEqual(package_hls.keyframe_expr("short"), "expr:gte(t,n_forced*2)")
        e = package_hls.keyframe_expr("episode")
        self.assertEqual(e, "expr:if(lt(t,4),gte(t,n_forced*2),gte(t,4+(n_forced-2)*4))")
        self.assertIn("-force_key_frames", self.capture("short"))


@unittest.skipUnless(HAVE_FFMPEG, "ffmpeg/ffprobe not installed")
class PackageHls(unittest.TestCase):
    def test_package_verify_and_layout(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 9)
            pkg = package_hls.package(src, "ep-test", "episode", ver="v1", out_dir=os.path.join(d, "o"),
                                      watermark="Kahani app\nK482")
            self.assertEqual(pkg.media_path, "v/ep-test/v1/master.m3u8")
            self.assertEqual(pkg.key_path, "k/ep-test/v1/key.bin")
            self.assertEqual(pkg.duration_sec, 9)
            self.assertEqual(pkg.renditions, ["720p", "480p", "360p", "240p"])  # 360x640 source: no 1080p
            for name in pkg.renditions:
                with open(os.path.join(pkg.local_dir, name, "index.m3u8")) as f:
                    pl = f.read()
                self.assertIn('#EXT-X-KEY:METHOD=AES-128,URI="/k/ep-test/v1/key.bin"', pl)
                self.assertNotIn("KEY_URI_PLACEHOLDER", pl)
                # 2 s, 2 s, then 4 s: same cut points in every rendition (aligned keyframes)
                self.assertEqual(extinf(pl), [2, 2, 4, 1], name)
                self.assertIn("#EXT-X-TARGETDURATION:4", pl)
            with open(os.path.join(pkg.local_dir, "master.m3u8")) as f:
                master = f.read()
            variants = stream_infs(master)
            # iPhones start on the first entry: 720p
            self.assertEqual([v[0] for v in variants],
                             ["720p/index.m3u8", "480p/index.m3u8", "360p/index.m3u8", "240p/index.m3u8"])
            self.assertEqual([v[1] for v in variants], ["720x1280", "480x854", "360x640", "240x426"])
            bw = {v[0].split("/")[0]: v[2] for v in variants}
            self.assertTrue(bw["240p"] < bw["360p"] < bw["480p"] < bw["720p"], bw)
            self.assertLess(bw["240p"], 450_000)
            self.assertLess(bw["360p"], 800_000)
            self.assertFalse(os.path.exists(os.path.join(pkg.local_dir, "key.bin")))
            self.assertEqual(os.path.getsize(pkg.key_file), 16)
            rep = package_hls.verify(pkg)
            self.assertEqual(rep["renditions"]["720p"]["height"], 1280)
            self.assertEqual(rep["renditions"]["480p"]["width"], 480)
            self.assertTrue(rep["encrypted_segments_unreadable_without_key"])
            self.assertTrue(pkg.poster_key.startswith("p/episode/ep-test/"))
            self.assertTrue(pkg.clip_key.startswith("p/clip/ep-test/"))

    def test_1080p_source_gets_a_1080p_rung(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 2, size="1080x1920")
            pkg = package_hls.package(src, "ep-hd", "episode", ver="v1", out_dir=os.path.join(d, "o"),
                                      make_clip=False, make_poster=False)
            self.assertEqual(pkg.renditions, ["720p", "1080p", "480p", "360p", "240p"])
            with open(os.path.join(pkg.local_dir, "master.m3u8")) as f:
                variants = stream_infs(f.read())
            self.assertEqual([v[1] for v in variants], ["720x1280", "1080x1920", "480x854", "360x640", "240x426"])
            bw = {v[0].split("/")[0]: v[2] for v in variants}
            self.assertTrue(bw["480p"] < bw["720p"] < bw["1080p"], bw)
            with open(os.path.join(pkg.local_dir, "1080p", "index.m3u8")) as f:
                pl = f.read()
            self.assertIn('#EXT-X-KEY:METHOD=AES-128,URI="/k/ep-hd/v1/key.bin"', pl)
            self.assertEqual(extinf(pl), [2], "fast start kept")
            rep = package_hls.verify(pkg)
            self.assertEqual((rep["renditions"]["1080p"]["width"], rep["renditions"]["1080p"]["height"]),
                             (1080, 1920))

    def test_720p_source_gets_no_1080p_rung(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 2, audio=False, size="720x1280")
            pkg = package_hls.package(src, "ep-sd", "episode", out_dir=os.path.join(d, "o"),
                                      make_clip=False, make_poster=False)
            self.assertEqual(pkg.renditions, ["720p", "480p", "360p", "240p"])
            self.assertFalse(os.path.exists(os.path.join(pkg.local_dir, "1080p")))
            with open(os.path.join(pkg.local_dir, "master.m3u8")) as f:
                self.assertNotIn("1080", f.read())

    def test_short_without_audio(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 4, audio=False)
            pkg = package_hls.package(src, "sh-test", "short", out_dir=os.path.join(d, "o"), make_clip=False)
            self.assertTrue(pkg.media_path.startswith("s/sh-test/"))
            self.assertFalse(pkg.has_audio)
            for name in pkg.renditions:
                with open(os.path.join(pkg.local_dir, name, "index.m3u8")) as f:
                    self.assertEqual(extinf(f.read()), [2, 2], name)  # shorts: 2 s throughout
            package_hls.verify(pkg)

    def test_tampered_key_fails_verify(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 4)
            pkg = package_hls.package(src, "ep-bad", out_dir=os.path.join(d, "o"), make_clip=False,
                                      make_poster=False)
            with open(pkg.key_file, "wb") as f:
                f.write(b"\x00" * 16)
            with self.assertRaises(package_hls.PackageError):
                package_hls.verify(pkg)

    def test_watermark_pam(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "w.pam")
            package_hls.render_watermark_pam("Kahani app\nK482", p, scale=2)
            with open(p, "rb") as f:
                data = f.read()
            self.assertTrue(data.startswith(b"P7\nWIDTH "))
            self.assertIn(b"TUPLTYPE RGB_ALPHA", data)


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 64  # upload() opens 8 connections at once; the default 5 resets some


class SupabaseKeys(unittest.TestCase):
    """New API keys: sb_secret_ in `apikey` only; legacy service_role JWT as a fallback."""

    LEGACY = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.c2ln"

    def test_secret_key_wins_over_legacy(self):
        from supabase_rest import secret_key_from_env
        self.assertEqual(secret_key_from_env({"SUPABASE_SECRET_KEY": " sb_secret_a ",
                                              "SUPABASE_SERVICE_ROLE_KEY": self.LEGACY}), "sb_secret_a")
        self.assertEqual(secret_key_from_env({"SUPABASE_SECRET_KEY": "", "SUPABASE_SERVICE_ROLE_KEY": self.LEGACY}),
                         self.LEGACY)
        self.assertEqual(secret_key_from_env({}), "")

    def test_headers_never_carry_a_non_jwt_bearer(self):
        from supabase_rest import key_headers
        self.assertEqual(key_headers("sb_secret_a"), {"apikey": "sb_secret_a"})
        self.assertEqual(key_headers(self.LEGACY), {"apikey": self.LEGACY, "Authorization": f"Bearer {self.LEGACY}"})
        with self.assertRaises(SystemExit):
            key_headers("sb_publishable_x")  # a public key cannot do server work

    def test_from_env_and_calls_use_the_secret_key(self):
        sent = []

        class Resp:
            def __enter__(self):
                return self

            def __exit__(self, *a):
                return False

            def read(self):
                return b"[]"

        def fake_urlopen(req, timeout=0):
            sent.append({k.lower(): v for k, v in req.header_items()})
            return Resp()

        env = {"SUPABASE_URL": "https://p.supabase.co", "SUPABASE_SECRET_KEY": "sb_secret_a",
               "SUPABASE_SERVICE_ROLE_KEY": self.LEGACY}
        with mock.patch.dict(os.environ, env, clear=False), \
                mock.patch("urllib.request.urlopen", fake_urlopen):
            sb = Supabase.from_env()
            sb.select("episodes", "select=id")
            sb.publish_catalog()
        self.assertEqual(len(sent), 2)
        for h in sent:
            self.assertEqual(h["apikey"], "sb_secret_a")
            self.assertNotIn("authorization", h)

    def test_legacy_fallback_warns(self):
        import io
        from contextlib import redirect_stderr
        from supabase_rest import warn_if_legacy_key
        for env, warned in (({"SUPABASE_SERVICE_ROLE_KEY": self.LEGACY}, True),
                            ({"SUPABASE_SECRET_KEY": "sb_secret_a", "SUPABASE_SERVICE_ROLE_KEY": self.LEGACY}, False)):
            err = io.StringIO()
            with redirect_stderr(err):
                warn_if_legacy_key(env)
            self.assertEqual("SUPABASE_SECRET_KEY=sb_secret_" in err.getvalue(), warned, env)

    def test_from_env_needs_a_key(self):
        env = {"SUPABASE_URL": "https://p.supabase.co", "SUPABASE_SECRET_KEY": "", "SUPABASE_SERVICE_ROLE_KEY": ""}
        with mock.patch.dict(os.environ, env, clear=False), self.assertRaises(SystemExit) as e:
            Supabase.from_env()
        self.assertIn("SUPABASE_SECRET_KEY", str(e.exception))


class FakeBackends:
    """Fake R2 (S3) + fake Supabase on localhost, reset for every test."""

    @classmethod
    def setUpClass(cls):
        cls.s3 = Server(("127.0.0.1", 0), FakeS3)
        cls.sb = Server(("127.0.0.1", 0), FakeSupabase)
        for s in (cls.s3, cls.sb):
            threading.Thread(target=s.serve_forever, daemon=True).start()
        cls.r2 = r2.R2Client(FAKE_AK, FAKE_SK, "kahani-media",
                             endpoint=f"http://127.0.0.1:{cls.s3.server_address[1]}", retries=0)
        cls.supa = Supabase(f"http://127.0.0.1:{cls.sb.server_address[1]}", SECRET_KEY)

    @classmethod
    def tearDownClass(cls):
        for s in (cls.s3, cls.sb):
            s.shutdown()
            s.server_close()

    def setUp(self):
        FakeS3.store.clear()
        FakeSupabase.calls.clear()
        FakeSupabase.tables.clear()
        FakeSupabase.authorization_headers.clear()

    def tearDown(self):
        # New sb_secret_ keys never travel as a Bearer (Supabase rejects them there).
        self.assertEqual(FakeSupabase.authorization_headers, [])


@unittest.skipUnless(HAVE_FFMPEG, "ffmpeg/ffprobe not installed")
class IncomingWorker(FakeBackends, unittest.TestCase):

    def test_job_success(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "raw.mp4")
            make_sample(src, 5)
            self.r2.put("incoming/abc.mp4", src, "video/mp4")
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "j1", "kind": "episode", "target_id": "ep-1", "incoming_key": "incoming/abc.mp4",
                            "status": "queued", "error": None, "created_at": "2026-12-01T00:00:00Z"}],
            "episodes": [{"id": "ep-1", "app_code": "K482", "poster_url": "", "clip_url": "", "duration_sec": 0}],
        })
        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com")
        self.assertEqual(res["status"], "done", res)
        ep = FakeSupabase.tables["episodes"][0]
        self.assertTrue(ep["media_path"].startswith("v/ep-1/") and ep["media_path"].endswith("/master.m3u8"))
        self.assertEqual(ep["media_ver"], res["media_ver"])
        self.assertEqual(ep["duration_sec"], 5)
        self.assertTrue(ep["poster_url"].startswith("https://media.example.com/p/episode/ep-1/"))
        self.assertTrue(ep["clip_url"].startswith("https://media.example.com/p/clip/ep-1/"))
        self.assertEqual(FakeSupabase.tables["media_jobs"][0]["status"], "done")
        keys = set(FakeS3.store)
        ver = res["media_ver"]
        self.assertIn(f"v/ep-1/{ver}/master.m3u8", keys)
        self.assertIn(f"v/ep-1/{ver}/720p/index.m3u8", keys)
        self.assertIn(f"v/ep-1/{ver}/480p/seg_00001.ts", keys)
        self.assertIn(f"k/ep-1/{ver}/key.bin", keys)
        self.assertEqual(len(FakeS3.store[f"k/ep-1/{ver}/key.bin"][0]), 16)
        self.assertNotIn("incoming/abc.mp4", keys)  # raw upload removed
        self.assertTrue(any(c[0] == "POST" and c[1].endswith("/functions/v1/publish-catalog")
                            for c in FakeSupabase.calls))
        # nothing left to do
        self.assertIsNone(package_incoming.process_once(self.supa, self.r2, "https://media.example.com"))

    def test_draft_only_upload_cannot_replace_a_newly_approved_video(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "raw.mp4")
            make_sample(src, 2)
            self.r2.put("incoming/new.mp4", src, "video/mp4")
        row = {"id": "sh-one", "status": "pending_review", "media_path": "s/sh-one/live/master.m3u8"}
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "job", "kind": "short", "target_id": "sh-one", "draft_only": True,
                            "incoming_key": "incoming/new.mp4", "status": "queued"}],
            "shorts": [row],
        })

        def approval_during_encode(*args, **kwargs):
            pkg = package_hls.package(*args, **kwargs)
            row["status"] = "published"
            return pkg

        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com",
                                            packager=approval_during_encode)
        self.assertEqual(res["status"], "failed")
        self.assertIn("Draft status changed", res["error"])
        self.assertEqual(row["media_path"], "s/sh-one/live/master.m3u8")

    def test_job_failure_is_recorded(self):
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "j2", "kind": "short", "target_id": "sh-x", "incoming_key": "incoming/missing.mp4",
                            "status": "queued", "error": None, "created_at": "2026-12-01T00:00:00Z"}],
            "shorts": [{"id": "sh-x", "poster_url": "https://keep/me.webp"}],
        })
        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com")
        self.assertEqual(res["status"], "failed")
        job = FakeSupabase.tables["media_jobs"][0]
        self.assertEqual(job["status"], "failed")
        self.assertIn("404", job["error"])
        self.assertFalse(any(c[0] == "POST" and "publish-catalog" in c[1] for c in FakeSupabase.calls))
        self.assertEqual(job["attempts"], 1)
        self.assertTrue(job["finished_at"])

    def test_stale_processing_jobs_are_requeued_then_failed(self):
        FakeSupabase.tables.update({"media_jobs": [
            {"id": "old1", "status": "processing", "attempts": 1, "started_at": "2026-12-01T00:00:00Z"},
            {"id": "old3", "status": "processing", "attempts": 3, "started_at": "2026-12-01T00:00:00Z"},
            {"id": "live", "status": "processing", "attempts": 1, "started_at": "2026-12-01T01:50:00Z"},
        ]})
        import datetime as dt
        now = dt.datetime(2026, 12, 1, 2, 0, tzinfo=dt.timezone.utc)
        self.assertEqual(package_incoming.requeue_stale(self.supa, now=now), 2)
        st = {j["id"]: j["status"] for j in FakeSupabase.tables["media_jobs"]}
        self.assertEqual(st, {"old1": "queued", "old3": "failed", "live": "processing"})

    def _queue_sample(self, seconds: int = 2) -> None:
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "raw.mp4")
            make_sample(src, seconds)
            self.r2.put("incoming/big.mp4", src, "video/mp4")
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "jb", "kind": "short", "target_id": "sh-big", "incoming_key": "incoming/big.mp4",
                            "status": "queued", "error": None, "created_at": "2026-12-01T00:00:00Z"}],
            "shorts": [{"id": "sh-big", "poster_url": ""}],
        })

    def test_oversized_upload_is_rejected_and_deleted(self):
        self._queue_sample()
        with mock.patch.dict(os.environ, {"PACKAGER_MAX_INPUT_MB": "0.001"}):
            res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com", publish=False)
        self.assertEqual(res["status"], "failed")
        self.assertIn("the limit is 0 MB", res["error"])
        self.assertNotIn("incoming/big.mp4", FakeS3.store)
        self.assertNotIn("media_path", FakeSupabase.tables["shorts"][0])

    def test_overlong_video_is_rejected_and_deleted(self):
        self._queue_sample(3)
        with mock.patch.dict(os.environ, {"PACKAGER_MAX_INPUT_SEC": "1"}):
            res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com", publish=False)
        self.assertEqual(res["status"], "failed")
        self.assertIn("the limit is 1 s", res["error"])
        self.assertNotIn("incoming/big.mp4", FakeS3.store)
        self.assertNotIn("media_path", FakeSupabase.tables["shorts"][0])

    def test_rejects_bad_incoming_key(self):
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "j3", "kind": "episode", "target_id": "ep-1", "incoming_key": "k/ep-1/v1/key.bin",
                            "status": "queued", "error": None, "created_at": "x"}],
            "episodes": [{"id": "ep-1"}],
        })
        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com")
        self.assertEqual(res["status"], "failed")
        self.assertIn("incoming/", res["error"])


@unittest.skipUnless(HAVE_FFMPEG, "ffmpeg/ffprobe not installed")
class Repackage(FakeBackends, unittest.TestCase):
    """repackage.py: a live row gets a new version from its original file."""

    LIVE = {"id": "ep-live", "status": "published", "access": "free", "app_code": "K101",
            "media_path": "v/ep-live/old1/master.m3u8", "media_ver": "old1", "duration_sec": 3,
            "poster_url": "https://media.example.com/p/episode/ep-live/keep.webp",
            "clip_url": "https://media.example.com/p/clip/ep-live/keep.mp4"}

    def run_repackage(self, seconds=3, row=None, **kw):
        FakeSupabase.tables["episodes"] = [dict(row or self.LIVE)]
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "original.mp4")
            make_sample(src, seconds)
            return repackage.repackage(src, "ep-live", self.supa, self.r2, "episode",
                                       "https://media.example.com", **kw)

    def test_live_row_switches_to_new_version_and_keeps_the_rest(self):
        res = self.run_repackage()
        row = FakeSupabase.tables["episodes"][0]
        ver = res["media_ver"]
        self.assertNotEqual(ver, "old1")
        self.assertEqual(row["media_path"], f"v/ep-live/{ver}/master.m3u8")
        self.assertEqual(row["media_ver"], ver)
        self.assertEqual(res["old_media_path"], "v/ep-live/old1/master.m3u8")
        for k in ("status", "access", "poster_url", "clip_url", "duration_sec"):
            self.assertEqual(row[k], self.LIVE[k], k)
        self.assertEqual(res["renditions"], ["720p", "480p", "360p", "240p"])
        keys = set(FakeS3.store)
        self.assertIn(f"v/ep-live/{ver}/master.m3u8", keys)
        self.assertIn(f"v/ep-live/{ver}/720p/seg_00001.ts", keys)
        self.assertIn(f"k/ep-live/{ver}/key.bin", keys)
        self.assertFalse(any(k.startswith("p/") for k in keys), "poster/clip kept, nothing new uploaded")
        patches = [c for c in FakeSupabase.calls if c[0] == "PATCH"]
        self.assertEqual(len(patches), 1)
        self.assertIn("media_ver=eq.old1", patches[0][1])  # guarded on the version read first

    def test_new_poster_and_clip_on_request(self):
        res = self.run_repackage(new_poster=True, new_clip=True)
        row = FakeSupabase.tables["episodes"][0]
        self.assertTrue(row["poster_url"].startswith("https://media.example.com/p/episode/ep-live/"))
        self.assertNotEqual(row["poster_url"], self.LIVE["poster_url"])
        self.assertTrue(row["clip_url"].startswith("https://media.example.com/p/clip/ep-live/"))
        self.assertEqual(res["clip_url"], row["clip_url"])

    def test_wrong_file_is_refused_before_encoding(self):
        with mock.patch.object(package_hls, "package") as pkg:
            with self.assertRaisesRegex(ValueError, "right file"):
                self.run_repackage(seconds=8, packager=pkg)
            pkg.assert_not_called()
        self.assertEqual(FakeSupabase.tables["episodes"][0]["media_ver"], "old1")
        self.assertEqual(FakeS3.store, {})

    def test_row_without_video_is_refused(self):
        with self.assertRaisesRegex(ValueError, "no packaged video"):
            self.run_repackage(row={"id": "ep-live", "media_path": None, "duration_sec": 3})
        with self.assertRaisesRegex(ValueError, "not found"):
            repackage.repackage("x.mp4", "nope", self.supa, self.r2)

    def test_video_replaced_meanwhile_is_not_overwritten(self):
        def admin_upload_during_encode(*args, **kwargs):
            pkg = package_hls.package(*args, **kwargs)
            FakeSupabase.tables["episodes"][0].update(media_ver="admin2", media_path="v/ep-live/admin2/master.m3u8")
            return pkg

        with self.assertRaisesRegex(ValueError, "changed while encoding"):
            self.run_repackage(packager=admin_upload_during_encode)
        self.assertEqual(FakeSupabase.tables["episodes"][0]["media_ver"], "admin2")

    def test_same_length(self):
        self.assertTrue(repackage.same_length(121.4, 120))
        self.assertTrue(repackage.same_length(1.0, 0))      # unknown duration: no check
        self.assertFalse(repackage.same_length(95.0, 120))
        self.assertTrue(repackage.same_length(605.0, 600))  # 5 % of a long one


@unittest.skipUnless(HAVE_FFMPEG, "ffmpeg/ffprobe not installed")
class HermesPublish(IncomingWorker):
    """publish_episode.py --video end-to-end (subprocess, fake R2 + fake Supabase)."""

    test_job_success = test_job_failure_is_recorded = test_rejects_bad_incoming_key = None

    def run_cli(self, *args):
        env = dict(os.environ,
                   SUPABASE_URL=self.supa.url, SUPABASE_SECRET_KEY=SECRET_KEY, SUPABASE_SERVICE_ROLE_KEY="",
                   R2_ENDPOINT=self.r2.endpoint, R2_ACCESS_KEY_ID=FAKE_AK, R2_SECRET_ACCESS_KEY=FAKE_SK,
                   MEDIA_BASE_URL="https://media.example.com")
        script = os.path.join(HERE, "..", "..", "hermes", "publish_episode.py")
        return subprocess.run([sys.executable, script, *args], env=env, capture_output=True, text=True)

    def test_video_packages_to_r2_and_publishes_catalog(self):
        FakeSupabase.tables["series"] = [{"id": "mahabharat-untold"}]
        meta = os.path.join(HERE, "..", "..", "hermes", "example_episode.json")
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "ep.mp4")
            make_sample(src, 5)
            p = self.run_cli("--meta", meta, "--video", src, "--approve")
        self.assertEqual(p.returncode, 0, p.stderr)
        row = FakeSupabase.tables["episodes"][0]
        self.assertEqual(row["status"], "published")
        self.assertTrue(row["media_path"].startswith("v/mahabharat-untold-02/"))
        self.assertEqual(row["video_url"], "")
        self.assertEqual(row["duration_sec"], 112)  # meta value wins over probe
        self.assertTrue(row["poster_url"].startswith("https://media.example.com/p/episode/mahabharat-untold-02/"))
        self.assertTrue(row["clip_url"].startswith("https://media.example.com/p/clip/mahabharat-untold-02/"))
        self.assertIn(row["media_path"], FakeS3.store)
        self.assertIn(f"k/mahabharat-untold-02/{row['media_ver']}/key.bin", FakeS3.store)
        self.assertTrue(any(c[1].endswith("/functions/v1/publish-catalog") for c in FakeSupabase.calls))

    def test_legacy_video_url_still_works(self):
        FakeSupabase.tables["series"] = [{"id": "mahabharat-untold"}]
        meta = os.path.join(HERE, "..", "..", "hermes", "example_episode.json")
        p = self.run_cli("--meta", meta, "--video-url", "https://cdn.example.com/a.mp4", "--no-catalog")
        self.assertEqual(p.returncode, 0, p.stderr)
        row = FakeSupabase.tables["episodes"][0]
        self.assertEqual(row["video_url"], "https://cdn.example.com/a.mp4")
        self.assertEqual(row["status"], "pending_review")
        self.assertNotIn("media_path", row)
        self.assertFalse(any("publish-catalog" in c[1] for c in FakeSupabase.calls))

    def test_free_launch_refuses_to_publish_restricted_content(self):
        FakeSupabase.tables["series"] = [{"id": "mahabharat-untold"}, {"id": "vip", "exclusive": True}]
        with open(os.path.join(HERE, "..", "..", "hermes", "example_episode.json"), encoding="utf-8") as f:
            example = json.load(f)
        with tempfile.TemporaryDirectory() as d:
            meta = os.path.join(d, "ep.json")
            for change in ({"access": "ad"}, {"access": "premium"}, {"series_id": "vip"}):
                with open(meta, "w", encoding="utf-8") as f:
                    json.dump({**example, **change}, f)
                p = self.run_cli("--meta", meta, "--video-url", "https://cdn.example.com/a.mp4", "--approve")
                self.assertNotEqual(p.returncode, 0, change)
                self.assertIn("free launch", p.stderr)
        self.assertNotIn("episodes", FakeSupabase.tables, "nothing written before the check")

        # --approve-id: an uploaded restricted row, a short linked to it, a short of an exclusive series.
        FakeSupabase.tables["episodes"] = [
            {"id": "ep-ad", "series_id": "mahabharat-untold", "access": "ad", "status": "pending_review"},
            {"id": "ep-free", "series_id": "mahabharat-untold", "access": "free", "status": "pending_review"},
        ]
        FakeSupabase.tables["shorts"] = [
            {"id": "sh-ad", "series_id": "mahabharat-untold", "episode_id": "ep-ad", "status": "pending_review"},
            {"id": "sh-vip", "series_id": "vip", "episode_id": None, "status": "pending_review"},
        ]
        for args in (("--approve-id", "ep-ad"), ("--short", "--approve-id", "sh-ad"),
                     ("--short", "--approve-id", "sh-vip")):
            p = self.run_cli(*args, "--no-catalog")
            self.assertNotEqual(p.returncode, 0, args)
            self.assertIn("Not published", p.stderr)
        self.assertFalse(any(c[0] == "PATCH" for c in FakeSupabase.calls))
        p = self.run_cli("--approve-id", "ep-free", "--no-catalog")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(FakeSupabase.tables["episodes"][1]["status"], "published")


if __name__ == "__main__":
    unittest.main()
