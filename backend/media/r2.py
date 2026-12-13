#!/usr/bin/env python3
"""Tiny Cloudflare R2 (S3 API) client — Python 3.9+ standard library only.

AWS Signature Version 4 (header and presigned-query flavours), path-style
URLs: https://<ACCOUNT_ID>.r2.cloudflarestorage.com/<bucket>/<key>

Environment (keep on the packaging server only, never in the app or on an AI agent's machine):
  R2_ACCOUNT_ID         Cloudflare dashboard > R2 > Account ID
  R2_ACCESS_KEY_ID      R2 > Manage API tokens > Create (Object Read & Write, bucket kahani-media)
  R2_SECRET_ACCESS_KEY  shown once when the token is created
  R2_BUCKET             default: kahani-media
  R2_ENDPOINT           optional override (e.g. a local test server)

CLI (handy for checks):
  python3 r2.py ls catalog/
  python3 r2.py put local.json catalog/v1.json
  python3 r2.py get catalog/v1.json out.json
  python3 r2.py presign-put incoming/test.mp4
"""

from __future__ import annotations

import datetime as _dt
import hashlib
import hmac
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from typing import BinaryIO, Dict, Iterator, List, Optional, Tuple, Union

ALGO = "AWS4-HMAC-SHA256"
UNSIGNED = "UNSIGNED-PAYLOAD"
EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()
_UNRESERVED = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"


# --------------------------------------------------------------- SigV4 core --

def uri_encode(s: str, keep_slash: bool = False) -> str:
    """RFC 3986 encoding as SigV4 requires (space -> %20, '~' kept)."""
    safe = _UNRESERVED + ("/" if keep_slash else "")
    return urllib.parse.quote(s, safe=safe)


def _hmac(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def signing_key(secret: str, date: str, region: str, service: str) -> bytes:
    k = _hmac(("AWS4" + secret).encode("utf-8"), date)
    k = _hmac(k, region)
    k = _hmac(k, service)
    return _hmac(k, "aws4_request")


def canonical_query(params: List[Tuple[str, str]]) -> str:
    enc = sorted((uri_encode(k), uri_encode(v)) for k, v in params)
    return "&".join(f"{k}={v}" for k, v in enc)


def _norm_header_value(v: str) -> str:
    return " ".join(str(v).strip().split())


def canonical_request(method: str, path: str, params: List[Tuple[str, str]],
                      headers: Dict[str, str], payload_hash: str,
                      double_encode: bool = False) -> Tuple[str, str]:
    """Returns (canonical_request, signed_headers). `path` is the raw (decoded) path.

    S3 encodes the path once; other AWS services (and the generic AWS SigV4
    test-suite) encode each segment twice.
    """
    cpath = uri_encode(path, keep_slash=True) or "/"
    if double_encode:
        cpath = uri_encode(cpath, keep_slash=True)
    hs = {k.lower().strip(): _norm_header_value(v) for k, v in headers.items()}
    names = sorted(hs)
    cheaders = "".join(f"{n}:{hs[n]}\n" for n in names)
    signed = ";".join(names)
    creq = "\n".join([method.upper(), cpath, canonical_query(params), cheaders, signed, payload_hash])
    return creq, signed


def sign_headers(method: str, url: str, headers: Dict[str, str], payload_hash: str,
                 access_key: str, secret_key: str, region: str, service: str,
                 amz_date: Optional[str] = None, double_encode: bool = False,
                 add_content_sha: bool = True) -> Dict[str, str]:
    """Returns a copy of `headers` with Host, X-Amz-Date, (X-Amz-Content-Sha256) and Authorization."""
    u = urllib.parse.urlsplit(url)
    amz_date = amz_date or _dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    date = amz_date[:8]
    out = dict(headers)
    lower = {k.lower() for k in out}
    if "host" not in lower:
        out["Host"] = u.netloc
    if "x-amz-date" not in lower:
        out["X-Amz-Date"] = amz_date
    if add_content_sha and "x-amz-content-sha256" not in lower:
        out["X-Amz-Content-Sha256"] = payload_hash
    params = urllib.parse.parse_qsl(u.query, keep_blank_values=True)
    creq, signed = canonical_request(method, urllib.parse.unquote(u.path) or "/", params, out,
                                     payload_hash, double_encode)
    scope = f"{date}/{region}/{service}/aws4_request"
    sts = "\n".join([ALGO, amz_date, scope, hashlib.sha256(creq.encode("utf-8")).hexdigest()])
    sig = hmac.new(signing_key(secret_key, date, region, service), sts.encode("utf-8"), hashlib.sha256).hexdigest()
    out["Authorization"] = f"{ALGO} Credential={access_key}/{scope}, SignedHeaders={signed}, Signature={sig}"
    return out


def presign_url(method: str, url: str, access_key: str, secret_key: str, region: str,
                service: str = "s3", expires: int = 3600, amz_date: Optional[str] = None,
                signed_headers: Optional[Dict[str, str]] = None) -> str:
    """Query-string SigV4 (presigned URL). Payload is UNSIGNED-PAYLOAD."""
    if not 1 <= expires <= 604800:
        raise ValueError("expires must be 1..604800 seconds")
    u = urllib.parse.urlsplit(url)
    amz_date = amz_date or _dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    date = amz_date[:8]
    scope = f"{date}/{region}/{service}/aws4_request"
    headers = {"Host": u.netloc}
    headers.update(signed_headers or {})
    names = ";".join(sorted(k.lower() for k in headers))
    params = urllib.parse.parse_qsl(u.query, keep_blank_values=True) + [
        ("X-Amz-Algorithm", ALGO),
        ("X-Amz-Credential", f"{access_key}/{scope}"),
        ("X-Amz-Date", amz_date),
        ("X-Amz-Expires", str(expires)),
        ("X-Amz-SignedHeaders", names),
    ]
    creq, _ = canonical_request(method, urllib.parse.unquote(u.path) or "/", params, headers, UNSIGNED)
    sts = "\n".join([ALGO, amz_date, scope, hashlib.sha256(creq.encode("utf-8")).hexdigest()])
    sig = hmac.new(signing_key(secret_key, date, region, service), sts.encode("utf-8"), hashlib.sha256).hexdigest()
    query = canonical_query(params) + "&X-Amz-Signature=" + sig
    return urllib.parse.urlunsplit((u.scheme, u.netloc, u.path, query, ""))


# ------------------------------------------------------------------ client --

class R2Error(RuntimeError):
    def __init__(self, status: int, message: str):
        super().__init__(f"R2 HTTP {status}: {message[:500]}")
        self.status = status


def _file_sha256(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class R2Client:
    def __init__(self, access_key: str, secret_key: str, bucket: str = "kahani-media",
                 account_id: str = "", endpoint: str = "", region: str = "auto",
                 timeout: int = 300, retries: int = 4):
        if not endpoint:
            if not account_id:
                raise ValueError("R2 account id or endpoint required")
            endpoint = f"https://{account_id}.r2.cloudflarestorage.com"
        self.endpoint = endpoint.rstrip("/")
        self.access_key, self.secret_key = access_key, secret_key
        self.bucket, self.region = bucket, region
        self.timeout, self.retries = timeout, retries

    @classmethod
    def from_env(cls) -> "R2Client":
        missing = [n for n in ("R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY") if not os.environ.get(n)]
        if not os.environ.get("R2_ACCOUNT_ID") and not os.environ.get("R2_ENDPOINT"):
            missing.append("R2_ACCOUNT_ID")
        if missing:
            raise SystemExit("Missing environment variable(s): " + ", ".join(missing))
        return cls(os.environ["R2_ACCESS_KEY_ID"], os.environ["R2_SECRET_ACCESS_KEY"],
                   os.environ.get("R2_BUCKET", "kahani-media"),
                   account_id=os.environ.get("R2_ACCOUNT_ID", ""),
                   endpoint=os.environ.get("R2_ENDPOINT", ""))

    def object_url(self, key: str = "", query: str = "") -> str:
        path = f"/{self.bucket}/" + (uri_encode(key, keep_slash=True) if key else "")
        return self.endpoint + path + (f"?{query}" if query else "")

    def _send(self, method: str, url: str, body: Union[bytes, str, None] = None,
              headers: Optional[Dict[str, str]] = None, expect=(200,)) -> Tuple[int, Dict[str, str], bytes]:
        headers = dict(headers or {})
        if isinstance(body, str):  # local file path
            payload_hash = _file_sha256(body)
            headers["Content-Length"] = str(os.path.getsize(body))
        elif isinstance(body, bytes):
            payload_hash = hashlib.sha256(body).hexdigest()
            headers["Content-Length"] = str(len(body))
        else:
            payload_hash = EMPTY_SHA256
        attempt = 0
        while True:
            attempt += 1
            data: Optional[Union[bytes, BinaryIO]] = body if isinstance(body, bytes) else None
            fh = open(body, "rb") if isinstance(body, str) else None
            if fh:
                data = fh
            signed = sign_headers(method, url, headers, payload_hash, self.access_key, self.secret_key,
                                  self.region, "s3")
            signed.pop("Host", None)  # urllib sets it
            req = urllib.request.Request(url, data=data, method=method, headers=signed)
            try:
                with urllib.request.urlopen(req, timeout=self.timeout) as r:
                    return r.status, {k.lower(): v for k, v in r.headers.items()}, r.read()
            except urllib.error.HTTPError as e:
                msg = e.read().decode("utf-8", "replace")
                if e.code in expect:
                    return e.code, {k.lower(): v for k, v in e.headers.items()}, msg.encode()
                if e.code >= 500 or e.code == 429:
                    if attempt <= self.retries:
                        time.sleep(min(2 ** attempt, 20))
                        continue
                raise R2Error(e.code, msg) from None
            except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
                if attempt <= self.retries:
                    time.sleep(min(2 ** attempt, 20))
                    continue
                raise R2Error(0, str(e)) from None
            finally:
                if fh:
                    fh.close()

    # -- operations -------------------------------------------------------

    def put(self, key: str, body: Union[bytes, str], content_type: str = "application/octet-stream",
            cache_control: Optional[str] = None) -> None:
        """Upload bytes, or a local file when `body` is a path string."""
        h = {"Content-Type": content_type}
        if cache_control:
            h["Cache-Control"] = cache_control
        self._send("PUT", self.object_url(key), body, h)

    def get(self, key: str) -> bytes:
        return self._send("GET", self.object_url(key))[2]

    def download(self, key: str, dest: str, max_bytes: Optional[int] = None) -> None:
        """Streams an object to a local file (large raw uploads). Stops past max_bytes."""
        url = self.object_url(key)
        signed = sign_headers("GET", url, {}, EMPTY_SHA256, self.access_key, self.secret_key, self.region, "s3")
        signed.pop("Host", None)
        req = urllib.request.Request(url, method="GET", headers=signed)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r, open(dest, "wb") as f:
                done = 0
                for chunk in iter(lambda: r.read(1 << 20), b""):
                    done += len(chunk)
                    if max_bytes is not None and done > max_bytes:
                        raise ValueError(f"object is larger than {max_bytes} bytes")
                    f.write(chunk)
        except urllib.error.HTTPError as e:
            raise R2Error(e.code, e.read().decode("utf-8", "replace")) from None

    def head(self, key: str) -> Optional[Dict[str, str]]:
        status, headers, _ = self._send("HEAD", self.object_url(key), expect=(200, 404))
        return headers if status == 200 else None

    def delete(self, key: str) -> None:
        self._send("DELETE", self.object_url(key), expect=(200, 204, 404))

    def list(self, prefix: str = "", max_keys: int = 1000) -> Iterator[Dict[str, object]]:
        """Yields {'key', 'size', 'etag', 'last_modified'} for every object under prefix."""
        token = None
        while True:
            params = [("list-type", "2"), ("prefix", prefix), ("max-keys", str(max_keys))]
            if token:
                params.append(("continuation-token", token))
            q = "&".join(f"{uri_encode(k)}={uri_encode(v)}" for k, v in params)
            body = self._send("GET", self.object_url("", q))[2]
            root = ET.fromstring(body)
            ns = root.tag[: root.tag.index("}") + 1] if root.tag.startswith("{") else ""
            for c in root.findall(f"{ns}Contents"):
                yield {
                    "key": c.findtext(f"{ns}Key", ""),
                    "size": int(c.findtext(f"{ns}Size", "0") or 0),
                    "etag": (c.findtext(f"{ns}ETag", "") or "").strip('"'),
                    "last_modified": c.findtext(f"{ns}LastModified", ""),
                }
            if (root.findtext(f"{ns}IsTruncated", "false") or "").lower() != "true":
                return
            token = root.findtext(f"{ns}NextContinuationToken")
            if not token:
                return

    def presign(self, method: str, key: str, expires: int = 3600,
                content_type: Optional[str] = None) -> str:
        """Presigned URL (e.g. PUT for browser uploads). If content_type is given
        it is signed, so the uploader must send exactly that Content-Type."""
        extra = {"Content-Type": content_type} if content_type else None
        return presign_url(method, self.object_url(key), self.access_key, self.secret_key,
                           self.region, "s3", expires, signed_headers=extra)


def _cli(argv: List[str]) -> None:
    if len(argv) < 2:
        print(__doc__)
        sys.exit(2)
    c = R2Client.from_env()
    cmd = argv[1]
    if cmd == "ls":
        for o in c.list(argv[2] if len(argv) > 2 else ""):
            print(f"{o['size']:>12}  {o['key']}")
    elif cmd == "put" and len(argv) == 4:
        c.put(argv[3], argv[2])
        print("ok")
    elif cmd == "get" and len(argv) == 4:
        c.download(argv[2], argv[3])
        print("ok")
    elif cmd == "presign-put" and len(argv) == 3:
        print(c.presign("PUT", argv[2]))
    else:
        print(__doc__)
        sys.exit(2)


if __name__ == "__main__":
    _cli(sys.argv)
