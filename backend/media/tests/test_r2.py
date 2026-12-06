"""SigV4 tests against AWS's published examples + a round-trip against a local
fake S3 server that independently re-verifies every signature.

Run:  python3 -m unittest discover -s backend/media/tests -v
"""

import hashlib
import hmac
import http.server
import os
import sys
import threading
import unittest
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import r2  # noqa: E402

# AWS SigV4 test suite (aws-sig-v4-test-suite) credentials.
SUITE_AK = "AKIDEXAMPLE"
SUITE_SK = "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY"
# Amazon S3 "Signature Calculations for the Authorization Header" examples.
S3_AK = "AKIAIOSFODNN7EXAMPLE"
S3_SK = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"


def sig_of(auth: str) -> str:
    return auth.rsplit("Signature=", 1)[1]


class AwsTestSuite(unittest.TestCase):
    """Vectors from AWS's aws-sig-v4-test-suite (service 'service', us-east-1)."""

    def sign(self, method, url):
        h = r2.sign_headers(method, url, {}, r2.EMPTY_SHA256, SUITE_AK, SUITE_SK, "us-east-1", "service",
                            amz_date="20150830T123600Z", double_encode=True, add_content_sha=False)
        return h["Authorization"]

    def test_get_vanilla(self):
        auth = self.sign("GET", "https://example.amazonaws.com/")
        self.assertEqual(
            auth,
            "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, "
            "SignedHeaders=host;x-amz-date, "
            "Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31")

    def test_get_vanilla_query_order_key_case(self):
        auth = self.sign("GET", "https://example.amazonaws.com/?Param2=value2&Param1=value1")
        self.assertEqual(sig_of(auth), "b97d918cfa904a5beff61c982a1b6f458b799221646efd99d3219ec94cdf2500")

    def test_post_vanilla(self):
        auth = self.sign("POST", "https://example.amazonaws.com/")
        self.assertEqual(sig_of(auth), "5da7c1a2acd57cee7505fc6676e4e544621c30862966e37dddb68e92efbe5d6b")

    def test_signing_key_example(self):
        # From the AWS "Examples of how to derive a signing key" docs page.
        k = r2.signing_key("wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY", "20120215", "us-east-1", "iam")
        self.assertEqual(k.hex(), "f4780e2d9f65fa895f9c67b32ce1baf0b0d8a43505a000a1a9e090d414db404d")


class AwsS3Examples(unittest.TestCase):
    """Examples from the Amazon S3 SigV4 documentation (examplebucket, 20130524)."""

    DATE = "20130524T000000Z"
    HOST = "https://examplebucket.s3.amazonaws.com"

    def test_get_object_with_range(self):
        h = r2.sign_headers("GET", self.HOST + "/test.txt", {"Range": "bytes=0-9"}, r2.EMPTY_SHA256,
                            S3_AK, S3_SK, "us-east-1", "s3", amz_date=self.DATE)
        self.assertEqual(sig_of(h["Authorization"]),
                         "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
        self.assertIn("SignedHeaders=host;range;x-amz-content-sha256;x-amz-date", h["Authorization"])

    def test_put_object(self):
        body = b"Welcome to Amazon S3."
        h = r2.sign_headers("PUT", self.HOST + "/test%24file.text",
                            {"Date": "Fri, 24 May 2013 00:00:00 GMT", "x-amz-storage-class": "REDUCED_REDUNDANCY"},
                            hashlib.sha256(body).hexdigest(), S3_AK, S3_SK, "us-east-1", "s3", amz_date=self.DATE)
        self.assertEqual(sig_of(h["Authorization"]),
                         "98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd")

    def test_get_bucket_lifecycle(self):
        h = r2.sign_headers("GET", self.HOST + "/?lifecycle", {}, r2.EMPTY_SHA256,
                            S3_AK, S3_SK, "us-east-1", "s3", amz_date=self.DATE)
        self.assertEqual(sig_of(h["Authorization"]),
                         "fea454ca298b7da1c68078a5d1bdbfbbe0d65c699e0f91ac7a200a0136783543")

    def test_list_objects(self):
        h = r2.sign_headers("GET", self.HOST + "/?max-keys=2&prefix=J", {}, r2.EMPTY_SHA256,
                            S3_AK, S3_SK, "us-east-1", "s3", amz_date=self.DATE)
        self.assertEqual(sig_of(h["Authorization"]),
                         "34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7")

    def test_presigned_get(self):
        url = r2.presign_url("GET", self.HOST + "/test.txt", S3_AK, S3_SK, "us-east-1", "s3",
                             expires=86400, amz_date=self.DATE)
        q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
        self.assertEqual(q["X-Amz-Signature"], "aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404")
        self.assertEqual(q["X-Amz-SignedHeaders"], "host")


# ----------------------------------------------------------- fake S3 server --

FAKE_AK, FAKE_SK = "test-access", "test-secret"


class FakeS3(http.server.BaseHTTPRequestHandler):
    store: dict = {}

    def log_message(self, *a):  # quiet
        pass

    def _verify(self, body: bytes) -> bool:
        u = urllib.parse.urlsplit(self.path)
        params = urllib.parse.parse_qsl(u.query, keep_blank_values=True)
        qd = dict(params)
        if "X-Amz-Signature" in qd:  # presigned
            names = qd["X-Amz-SignedHeaders"].split(";")
            headers = {n: self.headers.get(n, "") for n in names}
            ps = [(k, v) for k, v in params if k != "X-Amz-Signature"]
            creq, _ = r2.canonical_request(self.command, urllib.parse.unquote(u.path), ps, headers, r2.UNSIGNED)
            amz_date, scope = qd["X-Amz-Date"], qd["X-Amz-Credential"].split("/", 1)[1]
            given = qd["X-Amz-Signature"]
        else:
            auth = self.headers.get("Authorization", "")
            if not auth.startswith(r2.ALGO):
                return False
            parts = dict(p.strip().split("=", 1) for p in auth[len(r2.ALGO):].split(","))
            names = parts["SignedHeaders"].split(";")
            headers = {n: self.headers.get(n, "") for n in names}
            ph = self.headers.get("x-amz-content-sha256", "")
            if ph != r2.UNSIGNED and ph != hashlib.sha256(body).hexdigest():
                return False
            creq, _ = r2.canonical_request(self.command, urllib.parse.unquote(u.path), params, headers, ph)
            amz_date, scope = self.headers["x-amz-date"], parts["Credential"].split("/", 1)[1]
            given = parts["Signature"]
        date, region, service, _ = scope.split("/")
        sts = "\n".join([r2.ALGO, amz_date, scope, hashlib.sha256(creq.encode()).hexdigest()])
        want = hmac.new(r2.signing_key(FAKE_SK, date, region, service), sts.encode(), hashlib.sha256).hexdigest()
        return hmac.compare_digest(want, given)

    def _reply(self, code, body=b"", ctype="application/xml"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _key(self):
        path = urllib.parse.unquote(urllib.parse.urlsplit(self.path).path)
        return path.split("/", 2)[2] if path.count("/") >= 2 else ""

    def do_PUT(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if not self._verify(body):
            return self._reply(403, b"<Error>SignatureDoesNotMatch</Error>")
        self.store[self._key()] = (body, self.headers.get("Content-Type", ""))
        self._reply(200)

    def do_GET(self):
        if not self._verify(b""):
            return self._reply(403, b"<Error>SignatureDoesNotMatch</Error>")
        key = self._key()
        if key == "":
            q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(self.path).query))
            keys = sorted(k for k in self.store if k.startswith(q.get("prefix", "")))
            start = int(q.get("continuation-token", "0"))
            mk = int(q.get("max-keys", "1000"))
            page = keys[start:start + mk]
            more = start + mk < len(keys)
            xml = '<?xml version="1.0"?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
            for k in page:
                xml += f"<Contents><Key>{k}</Key><Size>{len(self.store[k][0])}</Size><ETag>\"x\"</ETag></Contents>"
            xml += f"<IsTruncated>{'true' if more else 'false'}</IsTruncated>"
            if more:
                xml += f"<NextContinuationToken>{start + mk}</NextContinuationToken>"
            return self._reply(200, (xml + "</ListBucketResult>").encode())
        if key not in self.store:
            return self._reply(404, b"<Error>NoSuchKey</Error>")
        self._reply(200, self.store[key][0], self.store[key][1])

    do_HEAD = do_GET

    def do_DELETE(self):
        if not self._verify(b""):
            return self._reply(403)
        self.store.pop(self._key(), None)
        self._reply(204)


class RoundTrip(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeS3)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.c = r2.R2Client(FAKE_AK, FAKE_SK, "kahani-media",
                            endpoint=f"http://127.0.0.1:{cls.srv.server_address[1]}", retries=0)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()

    def test_put_get_list_delete(self):
        self.c.put("v/ep 1/v1/master.m3u8", b"#EXTM3U\n", "application/vnd.apple.mpegurl")
        self.c.put("v/ep 1/v1/720p/seg_00001.ts", b"\x47" * 188, "video/mp2t")
        self.assertEqual(self.c.get("v/ep 1/v1/master.m3u8"), b"#EXTM3U\n")
        self.assertIsNotNone(self.c.head("v/ep 1/v1/720p/seg_00001.ts"))
        self.assertIsNone(self.c.head("nope"))
        keys = [o["key"] for o in self.c.list("v/ep 1/", max_keys=1)]  # forces pagination
        self.assertEqual(keys, ["v/ep 1/v1/720p/seg_00001.ts", "v/ep 1/v1/master.m3u8"])
        self.c.delete("v/ep 1/v1/master.m3u8")
        self.assertIsNone(self.c.head("v/ep 1/v1/master.m3u8"))

    def test_put_file_and_download(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "a.bin")
            with open(src, "wb") as f:
                f.write(os.urandom(300_000))
            self.c.put("incoming/a.bin", src)
            dst = os.path.join(d, "b.bin")
            self.c.download("incoming/a.bin", dst)
            with open(src, "rb") as a, open(dst, "rb") as b:
                self.assertEqual(a.read(), b.read())

    def test_presigned_put_and_get(self):
        url = self.c.presign("PUT", "incoming/x.mp4", 600, content_type="video/mp4")
        req = urllib.request.Request(url, data=b"raw", method="PUT", headers={"Content-Type": "video/mp4"})
        with urllib.request.urlopen(req) as r:
            self.assertEqual(r.status, 200)
        get = self.c.presign("GET", "incoming/x.mp4", 600)
        with urllib.request.urlopen(get) as r:
            self.assertEqual(r.read(), b"raw")
        # wrong content-type => signature mismatch
        bad = urllib.request.Request(url, data=b"raw", method="PUT", headers={"Content-Type": "text/plain"})
        with self.assertRaises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(bad)
        self.assertEqual(e.exception.code, 403)

    def test_bad_secret_rejected(self):
        c = r2.R2Client(FAKE_AK, "wrong", "kahani-media", endpoint=self.c.endpoint, retries=0)
        with self.assertRaises(r2.R2Error) as e:
            c.put("x", b"y")
        self.assertEqual(e.exception.status, 403)


if __name__ == "__main__":
    unittest.main()
