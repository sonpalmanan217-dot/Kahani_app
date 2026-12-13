"""Minimal Supabase REST + Edge Function client (stdlib only, server secret key).

Environment:
  SUPABASE_URL               https://<project>.supabase.co
  SUPABASE_SECRET_KEY        sb_secret_... : Project Settings > API Keys > Secret keys (server only!)
  SUPABASE_SERVICE_ROLE_KEY  legacy fallback (the old service_role JWT), used only when
                             SUPABASE_SECRET_KEY is empty. Supabase retires it in 2027.
  PUBLISH_CATALOG_URL        optional, default $SUPABASE_URL/functions/v1/publish-catalog

New sb_secret_ keys are not JWTs: they go ONLY in the `apikey` header (Supabase
rejects them as `Authorization: Bearer`). A legacy service_role JWT is also sent
as the Bearer, as before.
"""

from __future__ import annotations

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Mapping, Optional

SECRET_KEY_ENV = "SUPABASE_SECRET_KEY"
LEGACY_KEY_ENV = "SUPABASE_SERVICE_ROLE_KEY"


def is_jwt(token: str) -> bool:
    """Three base64url parts: a legacy key or a user access token (never sb_... keys)."""
    parts = token.split(".")
    return len(parts) == 3 and all(p and all(c.isalnum() or c in "-_" for c in p) for p in parts[:2])


def secret_key_from_env(environ: Optional[Mapping[str, str]] = None) -> str:
    """SUPABASE_SECRET_KEY (sb_secret_...), else the legacy SUPABASE_SERVICE_ROLE_KEY, else ''."""
    env = os.environ if environ is None else environ
    return (env.get(SECRET_KEY_ENV, "").strip() or env.get(LEGACY_KEY_ENV, "").strip())


def warn_if_legacy_key(environ: Optional[Mapping[str, str]] = None) -> None:
    """One stderr line when only the legacy service_role key is set."""
    env = os.environ if environ is None else environ
    if not env.get(SECRET_KEY_ENV, "").strip() and env.get(LEGACY_KEY_ENV, "").strip():
        print(f"warning: using the legacy {LEGACY_KEY_ENV}. publish-catalog refuses it on projects that have "
              f"new API keys; set {SECRET_KEY_ENV}=sb_secret_... (Supabase > Project Settings > API Keys).",
              file=sys.stderr)


def key_headers(key: str) -> Dict[str, str]:
    """`apikey` always; `Authorization: Bearer` only for a legacy JWT key."""
    if key.startswith("sb_publishable_"):
        raise SystemExit("The publishable key cannot do server work: set SUPABASE_SECRET_KEY to an sb_secret_ key.")
    h = {"apikey": key}
    if is_jwt(key):
        h["Authorization"] = f"Bearer {key}"
    return h


class SupabaseError(RuntimeError):
    def __init__(self, status: int, message: str):
        super().__init__(f"Supabase HTTP {status}: {message[:500]}")
        self.status = status


class Supabase:
    def __init__(self, url: str, service_key: str, functions_url: str = "", timeout: int = 60):
        self.url = url.rstrip("/")
        self.key = service_key
        self.functions_url = (functions_url or f"{self.url}/functions/v1").rstrip("/")
        self.timeout = timeout

    @classmethod
    def from_env(cls) -> "Supabase":
        missing = [n for n in ("SUPABASE_URL",) if not os.environ.get(n, "").strip()]
        if not secret_key_from_env():
            missing.append(f"{SECRET_KEY_ENV} (or legacy {LEGACY_KEY_ENV})")
        if missing:
            raise SystemExit("Missing environment variable(s): " + ", ".join(missing))
        fn = os.environ.get("FUNCTIONS_URL", "").strip()
        warn_if_legacy_key()
        return cls(os.environ["SUPABASE_URL"].strip(), secret_key_from_env(), fn)

    def _call(self, method: str, url: str, body: Any = None, headers: Optional[Dict[str, str]] = None,
              retries: int = 3) -> Any:
        h = {**key_headers(self.key), "Accept": "application/json"}
        data = None
        if body is not None:
            data = json.dumps(body, ensure_ascii=False).encode("utf-8")
            h["Content-Type"] = "application/json"
        h.update(headers or {})
        for attempt in range(retries + 1):
            req = urllib.request.Request(url, data=data, method=method, headers=h)
            try:
                with urllib.request.urlopen(req, timeout=self.timeout) as r:
                    raw = r.read()
                    return json.loads(raw) if raw else None
            except urllib.error.HTTPError as e:
                msg = e.read().decode("utf-8", "replace")
                if (e.code >= 500 or e.code == 429) and attempt < retries:
                    time.sleep(2 ** attempt)
                    continue
                raise SupabaseError(e.code, msg) from None
            except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
                if attempt < retries:
                    time.sleep(2 ** attempt)
                    continue
                raise SupabaseError(0, str(e)) from None

    def rest(self, method: str, table_and_query: str, body: Any = None, prefer: str = "") -> Any:
        headers = {"Prefer": prefer} if prefer else {}
        return self._call(method, f"{self.url}/rest/v1/{table_and_query}", body, headers)

    def select(self, table: str, query: str) -> List[Dict[str, Any]]:
        return self.rest("GET", f"{table}?{query}") or []

    def patch(self, table: str, query: str, values: Dict[str, Any], returning: bool = False) -> List[Dict[str, Any]]:
        return self.rest("PATCH", f"{table}?{query}", values,
                         "return=representation" if returning else "return=minimal") or []

    def rpc(self, fn: str, args: Dict[str, Any]) -> Any:
        return self._call("POST", f"{self.url}/rest/v1/rpc/{fn}", args)

    def publish_catalog(self) -> Any:
        url = os.environ.get("PUBLISH_CATALOG_URL", "").strip() or f"{self.functions_url}/publish-catalog"
        return self._call("POST", url, {})


def eq(value: str) -> str:
    return "eq." + urllib.parse.quote(str(value), safe="")
