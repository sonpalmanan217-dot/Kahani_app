"""Minimal Supabase REST + Edge Function client (stdlib only, service-role key).

Environment:
  SUPABASE_URL               https://<project>.supabase.co
  SUPABASE_SERVICE_ROLE_KEY  Project Settings > API > service_role (server only!)
  PUBLISH_CATALOG_URL        optional, default $SUPABASE_URL/functions/v1/publish-catalog
"""

from __future__ import annotations

import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional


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
        missing = [n for n in ("SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY") if not os.environ.get(n, "").strip()]
        if missing:
            raise SystemExit("Missing environment variable(s): " + ", ".join(missing))
        fn = os.environ.get("FUNCTIONS_URL", "").strip()
        return cls(os.environ["SUPABASE_URL"].strip(), os.environ["SUPABASE_SERVICE_ROLE_KEY"].strip(), fn)

    def _call(self, method: str, url: str, body: Any = None, headers: Optional[Dict[str, str]] = None,
              retries: int = 3) -> Any:
        h = {"apikey": self.key, "Authorization": f"Bearer {self.key}", "Accept": "application/json"}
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
