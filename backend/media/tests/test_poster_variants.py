"""poster_variants.py: naming rule, sizes, content type and cache headers,
idempotent backfill, and the packager/worker hooks.

Run:  python3 -m unittest discover -s backend/media/tests -v
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import package_hls  # noqa: E402
import package_incoming  # noqa: E402
import poster_variants as pv  # noqa: E402
from test_pipeline import HAVE_FFMPEG, FakeBackends, FakeS3, FakeSupabase, make_sample  # noqa: E402


def _encoder():
    try:
        return pv.pick_encoder()
    except pv.VariantError:
        return None


ENCODER = _encoder() if HAVE_FFMPEG else None
CAN_ENCODE = bool(HAVE_FFMPEG and ENCODER)


def make_image(path: str, size: str = "1080x1920") -> None:
    """A busy test picture (so the WebP sizes are realistic), jpg or png by extension."""
    cmd = ["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"testsrc2=size={size}:rate=1:duration=1",
           "-frames:v", "1"]
    if path.endswith(".jpg"):
        cmd += ["-q:v", "2"]
    subprocess.run(cmd + [path], check=True)


def read(path: str) -> bytes:
    with open(path, "rb") as f:
        return f.read()


def is_webp(data: bytes) -> bool:
    return data[:4] == b"RIFF" and data[8:12] == b"WEBP"


def webp_size(data: bytes) -> tuple:
    with tempfile.NamedTemporaryFile(suffix=".webp", delete=False) as f:
        f.write(data)
    try:
        return pv.image_size(f.name)
    finally:
        os.remove(f.name)


class MemoryR2:
    """In-memory stand-in for r2.R2Client that records every put."""

    def __init__(self):
        self.store = {}   # key -> (bytes, content_type, cache_control)
        self.puts = []

    def put(self, key, body, content_type="application/octet-stream", cache_control=None):
        data = read(body) if isinstance(body, str) else body
        self.store[key] = (data, content_type, cache_control)
        self.puts.append(key)

    def head(self, key):
        return {"content-length": str(len(self.store[key][0]))} if key in self.store else None

    def download(self, key, dest, max_bytes=None):
        data = self.store[key][0]
        if max_bytes is not None and len(data) > max_bytes:
            raise ValueError("too big")
        with open(dest, "wb") as f:
            f.write(data)

    def list(self, prefix=""):
        for k in sorted(self.store):
            if k.startswith(prefix):
                yield {"key": k, "size": len(self.store[k][0])}


class NamingRule(unittest.TestCase):
    def test_originals(self):
        for key in ("p/episode/ep-1/0123456789abcdef.jpg", "p/short/sh_x/ab12.webp",
                    "p/series/mahabharat/deadbeef.png", "p/genre/myth/abc.jpeg",
                    "p/episode/ep-live/keep.webp", "p/series/s/9f-2a.jpg"):
            self.assertTrue(pv.is_original(key), key)

    def test_not_originals(self):
        for key in ("p/episode/ep-1/ab12_w240.webp", "p/episode/ep-1/ab12_w720.webp",
                    "p/clip/ep-1/ab12.mp4", "p/clip/ep-1/ab12.jpg",  # clips are never posters
                    "p/episode/ep-1/ab12.gif", "p/episode/ab12.jpg", "p/episode/a/b/ab12.jpg",
                    "v/ep-1/v1/master.m3u8", "catalog/v1.json", "p/episode/ep-1/../x.jpg"):
            self.assertFalse(pv.is_original(key), key)

    def test_variant_keys(self):
        self.assertEqual(pv.variant_key("p/episode/ep-1/ab12.jpg", "w240"), "p/episode/ep-1/ab12_w240.webp")
        # a .webp original and its variants never collide
        self.assertEqual(pv.variant_keys("p/series/s/ab12.webp"),
                         ["p/series/s/ab12_w240.webp", "p/series/s/ab12_w720.webp"])

    def test_variant_settings_match_the_plan(self):
        self.assertEqual(pv.VARIANTS, (("w240", 240, 70), ("w720", 720, 75)))
        self.assertEqual(pv.IMMUTABLE, "public, max-age=31536000, immutable")
        self.assertEqual(pv.IMMUTABLE, package_hls.IMMUTABLE)


@unittest.skipUnless(CAN_ENCODE, "needs ffmpeg/ffprobe and a WebP encoder (ffmpeg+libwebp, cwebp or Pillow)")
class Encode(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.d, ignore_errors=True)

    def test_sizes_and_format(self):
        src = os.path.join(self.d, "poster.jpg")
        make_image(src)
        files = pv.make_variants(src, os.path.join(self.d, "o"), "p/episode/e/ab12.jpg")
        self.assertEqual(sorted(files), ["p/episode/e/ab12_w240.webp", "p/episode/e/ab12_w720.webp"])
        small, big = read(files["p/episode/e/ab12_w240.webp"]), read(files["p/episode/e/ab12_w720.webp"])
        self.assertTrue(is_webp(small) and is_webp(big))
        self.assertEqual(webp_size(small)[0], 240)
        self.assertAlmostEqual(webp_size(small)[1], 427, delta=1)  # 9:16 kept
        self.assertEqual(webp_size(big), (720, 1280))
        self.assertLess(len(small), 40_000)
        self.assertLess(len(big), 250_000)
        self.assertLess(len(small), len(big))
        self.assertLess(len(big), os.path.getsize(src))

    def test_never_upscales(self):
        src = os.path.join(self.d, "tiny.png")
        make_image(src, "200x356")
        files = pv.make_variants(src, os.path.join(self.d, "o"), "p/genre/g/t.png")
        self.assertEqual(webp_size(read(files["p/genre/g/t_w240.webp"])), (200, 356))
        self.assertEqual(webp_size(read(files["p/genre/g/t_w720.webp"])), (200, 356))

    def test_each_available_encoder(self):
        src = os.path.join(self.d, "poster.jpg")
        make_image(src, "540x960")
        have = []
        p = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], stdout=subprocess.PIPE, text=True)
        if "libwebp" in p.stdout:
            have.append("ffmpeg")
        if shutil.which("cwebp"):
            have.append("cwebp")
        if pv._has_pillow():
            have.append("pillow")
        self.assertTrue(have)
        for enc in have:
            dst = os.path.join(self.d, f"{enc}.webp")
            self.assertEqual(pv.encode_webp(src, dst, 240, 70, encoder=enc), 240)
            self.assertTrue(is_webp(read(dst)), enc)
            self.assertEqual(pv.image_size(dst)[0], 240, enc)

    def test_no_encoder_is_a_clear_error(self):
        with mock.patch.object(pv.shutil, "which", return_value=None), \
                mock.patch.object(pv, "_has_pillow", return_value=False), \
                mock.patch.dict(os.environ, {"KAHANI_WEBP_ENCODER": ""}):
            with self.assertRaises(pv.VariantError) as e:
                pv.pick_encoder()
        self.assertIn("No WebP encoder", str(e.exception))


def with_exif_orientation(path: str, orientation: int) -> None:
    """Inserts an EXIF APP1 segment with this orientation right after the JPEG's SOI."""
    tiff = (b"MM\x00\x2a\x00\x00\x00\x08" + (1).to_bytes(2, "big")
            + (0x0112).to_bytes(2, "big") + (3).to_bytes(2, "big") + (1).to_bytes(4, "big")
            + orientation.to_bytes(2, "big") + b"\x00\x00" + (0).to_bytes(4, "big"))
    body = b"Exif\x00\x00" + tiff
    data = read(path)
    assert data[:2] == b"\xff\xd8"
    with open(path, "wb") as f:
        f.write(data[:2] + b"\xff\xe1" + (len(body) + 2).to_bytes(2, "big") + body + data[2:])


class Orientation(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.d, ignore_errors=True)

    def test_reads_the_exif_tag(self):
        for o in range(1, 9):
            p = os.path.join(self.d, f"{o}.jpg")
            with open(p, "wb") as f:
                f.write(b"\xff\xd8\xff\xdb\x00\x04\x00\x00\xff\xd9")  # tiny JPEG-shaped bytes
            with_exif_orientation(p, o)
            self.assertEqual(pv.jpeg_orientation(p), o)

    def test_no_tag_or_not_a_jpeg_is_upright(self):
        p = os.path.join(self.d, "a.jpg")
        with open(p, "wb") as f:
            f.write(b"\xff\xd8\xff\xdb\x00\x04\x00\x00\xff\xd9")
        self.assertEqual(pv.jpeg_orientation(p), 1)
        with open(p, "wb") as f:
            f.write(b"\x89PNG\r\n\x1a\n")
        self.assertEqual(pv.jpeg_orientation(p), 1)
        self.assertEqual(pv.jpeg_orientation(os.path.join(self.d, "missing.jpg")), 1)
        self.assertEqual(pv.upright_source(p, self.d), p)

    @unittest.skipUnless(CAN_ENCODE, "needs ffmpeg/ffprobe and a WebP encoder")
    def test_a_rotated_phone_photo_gives_upright_variants(self):
        src = os.path.join(self.d, "phone.jpg")
        make_image(src, "1080x1920")  # stored portrait...
        with_exif_orientation(src, 6)  # ...shown rotated 90 degrees: landscape
        variants = [("pillow", True)] + ([("ffmpeg", False)] if shutil.which("ffmpeg") else [])
        for name, pillow in variants:
            if pillow and not pv._has_pillow():
                continue
            with mock.patch.object(pv, "_has_pillow", return_value=pillow):
                files = pv.make_variants(src, os.path.join(self.d, name), "p/episode/e/ab.jpg", encoder=ENCODER)
            small = webp_size(read(files["p/episode/e/ab_w240.webp"]))
            self.assertEqual(small[0], 240, name)
            self.assertAlmostEqual(small[1], 135, delta=1, msg=name)
            self.assertEqual(webp_size(read(files["p/episode/e/ab_w720.webp"]))[0], 720, name)
            self.assertEqual(sorted(os.listdir(os.path.join(self.d, name))),
                             ["poster_w240.webp", "poster_w720.webp"], name)  # no temp file left


@unittest.skipUnless(CAN_ENCODE, "needs ffmpeg/ffprobe and a WebP encoder")
class Backfill(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.d = tempfile.mkdtemp()
        cls.jpg = os.path.join(cls.d, "a.jpg")
        cls.png = os.path.join(cls.d, "b.png")
        make_image(cls.jpg)
        make_image(cls.png, "720x1280")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.d, ignore_errors=True)

    def bucket(self):
        c = MemoryR2()
        c.put("p/episode/ep-1/aaaa1111.jpg", self.jpg, "image/jpeg")
        c.put("p/series/s-1/bbbb2222.png", self.png, "image/png")
        c.put("p/short/sh-1/cccc3333.jpg", self.jpg, "image/jpeg")
        # sh-1 already has its small variant (from an earlier run)
        c.put("p/short/sh-1/cccc3333_w240.webp", b"RIFF....WEBPold", pv.WEBP, pv.IMMUTABLE)
        c.put("p/clip/ep-1/dddd.mp4", b"not a poster", "video/mp4")
        c.puts.clear()
        return c

    def test_dry_run_writes_nothing(self):
        c = self.bucket()
        before = dict(c.store)
        counts = pv.sweep(c, dry_run=True, report=lambda *a, **k: None)
        self.assertEqual(counts["posters"], 3)
        self.assertEqual(counts["would_make"], 3)
        self.assertEqual(counts["made"], 0)
        self.assertEqual(c.store, before)
        self.assertEqual(c.puts, [])

    def test_backfill_then_rerun_is_a_no_op(self):
        c = self.bucket()
        counts = pv.sweep(c, report=lambda *a, **k: None)
        self.assertEqual((counts["posters"], counts["made"], counts["failed"]), (3, 3, 0))
        self.assertEqual(sorted(c.puts), sorted([
            "p/episode/ep-1/aaaa1111_w240.webp", "p/episode/ep-1/aaaa1111_w720.webp",
            "p/series/s-1/bbbb2222_w240.webp", "p/series/s-1/bbbb2222_w720.webp",
            "p/short/sh-1/cccc3333_w720.webp",  # the existing _w240 is left alone
        ]))
        self.assertEqual(c.store["p/short/sh-1/cccc3333_w240.webp"][0], b"RIFF....WEBPold")
        for k in c.puts:
            data, ctype, cache = c.store[k]
            self.assertEqual(ctype, "image/webp", k)
            self.assertEqual(cache, "public, max-age=31536000, immutable", k)
            self.assertTrue(is_webp(data), k)
        self.assertEqual(webp_size(c.store["p/series/s-1/bbbb2222_w240.webp"][0])[0], 240)
        # originals untouched
        self.assertEqual(c.store["p/episode/ep-1/aaaa1111.jpg"][0], read(self.jpg))
        c.puts.clear()
        again = pv.sweep(c, report=lambda *a, **k: None)
        self.assertEqual((again["ok"], again["made"]), (3, 0))
        self.assertEqual(c.puts, [])

    def test_force_remakes(self):
        c = self.bucket()
        res = pv.ensure_variants(c, "p/short/sh-1/cccc3333.jpg", force=True)
        self.assertEqual(res["status"], "made")
        self.assertTrue(is_webp(c.store["p/short/sh-1/cccc3333_w240.webp"][0]))
        self.assertNotEqual(c.store["p/short/sh-1/cccc3333_w240.webp"][0], b"RIFF....WEBPold")

    def test_single_key_uses_head_checks(self):
        c = self.bucket()
        self.assertEqual(pv.ensure_variants(c, "p/episode/ep-1/aaaa1111.jpg", dry_run=True)["status"], "would_make")
        self.assertEqual(pv.ensure_variants(c, "p/episode/ep-1/aaaa1111.jpg")["status"], "made")
        self.assertEqual(pv.ensure_variants(c, "p/episode/ep-1/aaaa1111.jpg")["status"], "ok")
        with self.assertRaises(pv.VariantError):
            pv.ensure_variants(c, "p/clip/ep-1/dddd.mp4")

    def test_a_broken_image_does_not_stop_the_rest(self):
        c = self.bucket()
        c.put("p/episode/ep-0/0000.jpg", b"not an image", "image/jpeg")
        seen = []
        counts = pv.sweep(c, report=lambda msg, **kv: seen.append((msg, kv.get("key"))))
        self.assertEqual((counts["posters"], counts["made"], counts["failed"]), (4, 3, 1))
        self.assertIn(("poster variant failed", "p/episode/ep-0/0000.jpg"), seen)
        self.assertNotIn("p/episode/ep-0/0000_w240.webp", c.store)

    def test_failed_posters_are_not_retried_with_a_skip_set(self):
        c = self.bucket()
        c.put("p/episode/ep-0/0000.jpg", b"not an image", "image/jpeg")
        skip = set()
        quiet = lambda *a, **k: None  # noqa: E731
        self.assertEqual(pv.sweep(c, report=quiet, skip=skip)["failed"], 1)
        self.assertEqual(skip, {"p/episode/ep-0/0000.jpg"})
        with mock.patch.object(pv, "ensure_variants", wraps=pv.ensure_variants) as ens:
            again = pv.sweep(c, report=quiet, skip=skip)
        self.assertEqual((again["ok"], again["failed"]), (3, 1))
        self.assertNotIn("p/episode/ep-0/0000.jpg", [call.args[1] for call in ens.call_args_list])

    def test_a_network_error_is_retried_with_backoff_not_skipped(self):
        c = self.bucket()
        real = c.download
        calls = {"n": 0}

        def flaky(key, dest, max_bytes=None):
            if key == "p/series/s-1/bbbb2222.png" and calls["n"] == 0:
                calls["n"] += 1
                raise TimeoutError("R2 read timed out")
            return real(key, dest, max_bytes)

        c.download = flaky
        skip, retry, now = set(), {}, [1000.0]
        quiet = lambda *a, **k: None  # noqa: E731
        first = pv.sweep(c, report=quiet, skip=skip, retry=retry, clock=lambda: now[0])
        self.assertEqual((first["made"], first["failed"], first["transient"]), (2, 1, 1))
        self.assertEqual(skip, set())  # a blip never blocks the poster for good
        self.assertEqual(retry, {"p/series/s-1/bbbb2222.png": (1, 1000.0 + pv.TRANSIENT_BACKOFF_SEC[0])})
        now[0] += 60  # inside the backoff: not tried
        with mock.patch.object(pv, "ensure_variants", wraps=pv.ensure_variants) as ens:
            mid = pv.sweep(c, report=quiet, skip=skip, retry=retry, clock=lambda: now[0])
        self.assertEqual(mid["deferred"], 1)
        self.assertNotIn("p/series/s-1/bbbb2222.png", [call.args[1] for call in ens.call_args_list])
        now[0] += pv.TRANSIENT_BACKOFF_SEC[0]  # backoff over: retried and made
        last = pv.sweep(c, report=quiet, skip=skip, retry=retry, clock=lambda: now[0])
        self.assertEqual((last["made"], last["failed"]), (1, 0))
        self.assertEqual(retry, {})
        self.assertIn("p/series/s-1/bbbb2222_w240.webp", c.store)

    def test_backoff_grows_and_caps(self):
        c = MemoryR2()
        c.put("p/episode/e/ab.jpg", b"x", "image/jpeg")
        c.download = mock.Mock(side_effect=ConnectionResetError("reset"))
        retry, now = {}, [0.0]
        quiet = lambda *a, **k: None  # noqa: E731
        waits = []
        for _ in range(5):
            pv.sweep(c, report=quiet, skip=set(), retry=retry, clock=lambda: now[0])
            n, at = retry["p/episode/e/ab.jpg"]
            waits.append(at - now[0])
            now[0] = at
        self.assertEqual(waits, [900, 3600, 21600, 21600, 21600])

    def test_a_sweep_stops_after_too_many_network_errors(self):
        c = MemoryR2()
        for i in range(12):
            c.put(f"p/episode/e{i}/ab{i:02d}.jpg", b"x", "image/jpeg")
        c.download = mock.Mock(side_effect=OSError("R2 unreachable"))
        retry = {}
        counts = pv.sweep(c, report=lambda *a, **k: None, skip=set(), retry=retry, clock=lambda: 0.0)
        self.assertEqual(counts["transient"], pv.MAX_TRANSIENT_PER_SWEEP)
        self.assertEqual(c.download.call_count, pv.MAX_TRANSIENT_PER_SWEEP)
        self.assertEqual(len(retry), pv.MAX_TRANSIENT_PER_SWEEP)

    def test_a_missing_encoder_marks_no_poster(self):
        c = self.bucket()
        skip, retry = set(), {}
        with mock.patch.object(pv, "pick_encoder", side_effect=pv.VariantError("No WebP encoder: install")):
            with self.assertRaises(pv.VariantError):
                pv.sweep(c, report=lambda *a, **k: None, skip=skip, retry=retry)
        self.assertEqual((skip, retry), (set(), {}))  # installing an encoder fixes all, no restart
        self.assertEqual(pv.sweep(c, report=lambda *a, **k: None, skip=skip, retry=retry)["made"], 3)

    def test_failure_classes(self):
        self.assertTrue(pv.is_permanent_failure(pv.VariantError("ffmpeg failed")))
        self.assertTrue(pv.is_permanent_failure(ValueError("object is larger than")))
        for e in (TimeoutError(), ConnectionResetError(), OSError(), RuntimeError("R2 HTTP 503"),
                  subprocess.TimeoutExpired("cwebp", 300)):
            self.assertFalse(pv.is_permanent_failure(e), e)

    def test_prefix_and_limit(self):
        c = self.bucket()
        counts = pv.sweep(c, prefixes=["p/series/"], report=lambda *a, **k: None)
        self.assertEqual((counts["posters"], counts["made"]), (1, 1))
        c = self.bucket()
        counts = pv.sweep(c, limit=1, report=lambda *a, **k: None)
        self.assertEqual(counts["made"], 1)


@unittest.skipUnless(CAN_ENCODE, "needs ffmpeg/ffprobe and a WebP encoder")
class AgainstFakeS3(FakeBackends, unittest.TestCase):
    """Real R2Client (signed list/get/put) against the fake S3 server."""

    def test_sweep_over_s3(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "p.jpg")
            make_image(src, "1080x1920")
            self.r2.put("p/episode/ep-9/feedface.jpg", src, "image/jpeg")
        counts = pv.sweep(self.r2, report=lambda *a, **k: None)
        self.assertEqual(counts["made"], 1)
        body, ctype = FakeS3.store["p/episode/ep-9/feedface_w720.webp"]
        self.assertEqual(ctype, "image/webp")
        self.assertEqual(webp_size(body), (720, 1280))
        self.assertEqual(pv.sweep(self.r2, report=lambda *a, **k: None)["ok"], 1)


@unittest.skipUnless(CAN_ENCODE, "needs ffmpeg/ffprobe and a WebP encoder")
class PackagerEmitsVariants(FakeBackends, unittest.TestCase):
    def test_package_hls_makes_and_uploads_variants_before_the_poster(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 2, audio=False)
            pkg = package_hls.package(src, "ep-v", "episode", ver="v1", out_dir=os.path.join(d, "o"),
                                      make_clip=False)
            self.assertEqual(sorted(pkg.poster_variants), sorted(pv.variant_keys(pkg.poster_key)))
            c = MemoryR2()
            package_hls.upload(pkg, c)
        order = c.puts
        for vk in pv.variant_keys(pkg.poster_key):
            self.assertLess(order.index(vk), order.index(pkg.poster_key))
            self.assertEqual(c.store[vk][1:], ("image/webp", pv.IMMUTABLE))
        # the 360x640 sample's poster is 720x1280 (letterboxed): w720 is full size, w240 is small
        self.assertEqual(webp_size(c.store[pv.variant_key(pkg.poster_key, "w720")][0]), (720, 1280))
        self.assertEqual(webp_size(c.store[pv.variant_key(pkg.poster_key, "w240")][0])[0], 240)

    def test_missing_encoder_does_not_fail_packaging(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "in.mp4")
            make_sample(src, 2, audio=False)
            with mock.patch.object(pv, "pick_encoder", side_effect=pv.VariantError("No WebP encoder")):
                pkg = package_hls.package(src, "ep-n", "short", ver="v1", out_dir=os.path.join(d, "o"),
                                          make_clip=False)
        self.assertTrue(pkg.poster_key)
        self.assertEqual(pkg.poster_variants, {})

    def test_any_variant_error_does_not_fail_packaging(self):
        for err in (subprocess.TimeoutExpired("cwebp", 300), FileNotFoundError("no-such-encoder"),
                    ValueError("bad ffprobe json")):
            with tempfile.TemporaryDirectory() as d:
                src = os.path.join(d, "in.mp4")
                make_sample(src, 2, audio=False)
                with mock.patch.object(pv, "make_variants", side_effect=err):
                    pkg = package_hls.package(src, "ep-t", "short", ver="v1", out_dir=os.path.join(d, "o"),
                                              make_clip=False)
            self.assertTrue(pkg.poster_key, err)
            self.assertEqual(pkg.poster_variants, {}, err)

    def test_worker_job_uploads_variants_for_its_poster(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "raw.mp4")
            make_sample(src, 2, audio=False)
            self.r2.put("incoming/v.mp4", src, "video/mp4")
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "jv", "kind": "short", "target_id": "sh-v", "incoming_key": "incoming/v.mp4",
                            "status": "queued", "error": None, "created_at": "2026-12-01T00:00:00Z"}],
            "shorts": [{"id": "sh-v", "poster_url": ""}],
        })
        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com", publish=False)
        self.assertEqual(res["status"], "done", res)
        key = FakeSupabase.tables["shorts"][0]["poster_url"].split("https://media.example.com/", 1)[1]
        for vk in pv.variant_keys(key):
            self.assertEqual(FakeS3.store[vk][1], "image/webp", vk)

    def test_worker_job_makes_variants_for_a_kept_admin_poster(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "raw.mp4")
            make_sample(src, 2, audio=False)
            self.r2.put("incoming/w.mp4", src, "video/mp4")
            img = os.path.join(d, "admin.jpg")
            make_image(img)
            self.r2.put("p/short/sh-w/0a0a0a0a.jpg", img, "image/jpeg")
        admin_url = "https://media.example.com/p/short/sh-w/0a0a0a0a.jpg"
        FakeSupabase.tables.update({
            "media_jobs": [{"id": "jw", "kind": "short", "target_id": "sh-w", "incoming_key": "incoming/w.mp4",
                            "status": "queued", "error": None, "created_at": "2026-12-01T00:00:00Z"}],
            "shorts": [{"id": "sh-w", "poster_url": admin_url}],
        })
        res = package_incoming.process_once(self.supa, self.r2, "https://media.example.com", publish=False)
        self.assertEqual(res["status"], "done", res)
        self.assertEqual(FakeSupabase.tables["shorts"][0]["poster_url"], admin_url)  # admin poster wins
        self.assertEqual(webp_size(FakeS3.store["p/short/sh-w/0a0a0a0a_w240.webp"][0])[0], 240)
        self.assertEqual(webp_size(FakeS3.store["p/short/sh-w/0a0a0a0a_w720.webp"][0])[0], 720)

    def test_worker_sweep_never_raises(self):
        with mock.patch.object(pv, "sweep", side_effect=RuntimeError("R2 down")):
            package_incoming.sweep_variants(self.r2)  # logged, not raised
        with mock.patch.object(pv, "ensure_variants", side_effect=RuntimeError("R2 down")):
            package_incoming.ensure_poster_variants(self.r2, "p/short/x/ab.jpg")


if __name__ == "__main__":
    unittest.main()
