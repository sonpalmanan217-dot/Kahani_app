#!/usr/bin/env python3
"""Kahani client for scoped agents. Python 3.9+, no extra packages.

Set KAHANI_API_URL and KAHANI_AGENT_KEY in the process environment.
Run "kahani.py describe" for the tools available to this key. See README.md.
"""
from __future__ import annotations

import argparse
import http.client
import json
import mimetypes
import os
from pathlib import Path
import re
import sys
import urllib.error
import urllib.parse
import urllib.request


class KahaniError(Exception):
    def __init__(self, code: str, detail: str = "", status: int = 0):
        super().__init__(code + (": " + detail if detail else ""))
        self.code = code
        self.detail = detail
        self.status = status


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    # Never redirect a key or a signed upload to a different URL.
    def redirect_request(self, *args, **kwargs):
        return None


def _url(value: str, *, upload: bool = False, local: bool = False) -> str:
    try:
        parts = urllib.parse.urlsplit(value)
        allow_http = local and parts.scheme == "http" and parts.hostname in ("localhost", "127.0.0.1", "::1")
        if (parts.hostname and (parts.scheme == "https" or allow_http)
                and parts.username is None and parts.password is None and not parts.fragment
                and (upload or not parts.query) and not re.search(r"[\s\\]", value)):
            return value
    except (TypeError, ValueError):
        pass
    if upload:
        raise KahaniError("invalid_upload_url")
    raise KahaniError("invalid_endpoint", "Set KAHANI_API_URL to the full HTTPS URL ending in /functions/v1/hermes.")


def _file(path, purpose: str) -> Path:
    path = Path(path)
    allowed = (".webp", ".jpg", ".jpeg", ".png") if purpose == "poster" else (".mp4", ".mov", ".m4v", ".webm", ".mkv")
    if path.suffix.lower() not in allowed or not path.is_file() or path.stat().st_size == 0:
        raise KahaniError("invalid_file", f"Supply a non-empty {purpose} file ({', '.join(allowed)}).")
    return path


class Kahani:
    def __init__(self, url: str, key: str):
        self.url = _url(url, local=True)
        if not re.fullmatch(r"kh_[0-9a-f]{64}", key or ""):
            raise KahaniError("invalid_key", "Use KAHANI_AGENT_KEY from Settings → Hermes agents.")
        self._key = key
        self._http = urllib.request.build_opener(_NoRedirect)

    @classmethod
    def from_env(cls) -> Kahani:
        return cls(os.getenv("KAHANI_API_URL", "").strip(), os.getenv("KAHANI_AGENT_KEY", "").strip())

    def call(self, action: str, **fields):
        """Run any JSON tool, returning the data field. Never retry writes blindly."""
        body = json.dumps({"action": action, "input": fields}, ensure_ascii=False, allow_nan=False).encode()
        req = urllib.request.Request(self.url, body, {
            "Authorization": "Bearer " + self._key, "Content-Type": "application/json",
        })
        try:
            with self._http.open(req, timeout=60) as response:
                result = json.load(response)
        except urllib.error.HTTPError as error:
            with error:
                try:
                    failure = json.load(error)
                except ValueError:
                    failure = None
            code, detail = "http_error", ""
            if isinstance(failure, dict) and re.fullmatch(r"[a-z_]{1,64}", str(failure.get("error"))):
                code = failure["error"]
                detail = str(failure.get("detail", ""))[:250].replace(self._key, "[redacted]")
            raise KahaniError(code, detail, error.code) from None
        except (OSError, http.client.HTTPException, ValueError):
            raise KahaniError("request_failed", "Check connectivity and verify the last operation before retrying.") from None
        if not isinstance(result, dict) or result.get("ok") is not True or "data" not in result:
            raise KahaniError("invalid_response")
        return result["data"]

    def _put(self, ticket: dict, path: Path):
        if ticket.get("method") != "PUT":
            raise KahaniError("invalid_ticket")
        url = _url(ticket.get("upload_url", ""), upload=True, local=self.url.startswith("http://"))
        # A separate request with no Authorization header. urllib streams the
        # file object and the explicit length avoids chunked encoding on R2.
        try:
            with path.open("rb") as source:
                headers = {"Content-Type": mimetypes.guess_type(path.name)[0] or "application/octet-stream",
                           "Content-Length": str(os.fstat(source.fileno()).st_size)}
                request = urllib.request.Request(url, source, headers, method="PUT")
                with self._http.open(request, timeout=600):
                    pass
        except urllib.error.HTTPError as error:
            error.close()
            raise KahaniError("upload_failed", status=error.code) from None
        except (OSError, http.client.HTTPException, ValueError):
            raise KahaniError("upload_failed") from None

    def upload(self, kind: str, target: str, path, purpose: str = "video") -> dict:
        """Stream a local file. Video returns job status. Poster returns a public URL to save separately."""
        if purpose not in ("video", "poster"):
            raise KahaniError("invalid_purpose")
        path = _file(path, purpose)
        ticket = self.call("request_upload", kind=kind, id=target, purpose=purpose, ext=path.suffix[1:].lower())
        job = ticket.get("job_id")
        if (purpose == "video" and not job) or (purpose == "poster" and not ticket.get("public_url")):
            raise KahaniError("invalid_ticket")
        try:
            self._put(ticket, path)
        except KahaniError:
            if job:
                try:
                    self.call("finish_upload", job_id=job, status="cancelled")
                except KahaniError:
                    pass
            raise
        if purpose == "poster":
            return {"public_url": ticket["public_url"]}
        try:
            return self.call("finish_upload", job_id=job, status="queued")
        except KahaniError as error:
            raise KahaniError(error.code, f"File sent. Check job {job} with list_media_jobs. "
                              "If still uploading, retry finish_upload with status queued.", error.status) from None

    def submit(self, kind: str, metadata: dict, video, poster=None) -> dict:
        """Create a new draft and queue its video. Existing IDs always fail without overwriting."""
        if kind not in ("episode", "short") or not isinstance(metadata, dict) or not metadata.get("id"):
            raise KahaniError("invalid_input", "Use episode or short and include a stable id.")
        if metadata.get("video_url"):
            raise KahaniError("invalid_input", "Remove video_url before attaching a protected video.")
        video = _file(video, "video")
        if poster:
            poster = _file(poster, "poster")
        row = self.call("create_" + kind, **metadata)
        target = row["id"]
        try:
            if poster:
                image = self.upload(kind, target, poster, "poster")
                self.call("update_" + kind, id=target, poster_url=image["public_url"],
                          expected_updated_at=row["updated_at"])
            job = self.upload(kind, target, video)
        except KahaniError as error:
            raise KahaniError(error.code, f"Draft {target} exists. {error.detail} "
                              "Inspect the draft and jobs before retrying.", error.status) from None
        return {"id": target, "status": row["status"], "job": job}


def _object(raw: str) -> dict:
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise KahaniError("invalid_input", "Expected a JSON object.")
    return data


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", help="describe, any available tool name, submit or upload")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--json", help="tool input as a JSON object")
    source.add_argument("--input", help="tool input file or - for stdin")
    parser.add_argument("--kind", choices=["episode", "short", "genre", "series"], help="for submit or upload")
    parser.add_argument("--id", help="existing target for upload")
    parser.add_argument("--meta", help="JSON metadata file for submit")
    parser.add_argument("--video", help="local video for submit or upload")
    parser.add_argument("--poster", help="local image for submit or upload")
    args = parser.parse_args(argv)
    try:
        api = Kahani.from_env()
        if args.action in ("submit", "upload") and (args.input is not None or args.json is not None):
            parser.error("use file options for submit and upload")
        if args.action == "submit":
            if not (args.meta and args.video and args.kind in ("episode", "short")) or args.id:
                parser.error("submit needs --kind episode|short --meta FILE --video FILE [--poster FILE]")
            metadata = _object(Path(args.meta).read_text(encoding="utf-8"))
            data = api.submit(args.kind, metadata, args.video, args.poster)
        elif args.action == "upload":
            if not (args.kind and args.id) or bool(args.video) == bool(args.poster) or args.meta:
                parser.error("upload needs --kind KIND --id ID and either --video FILE or --poster FILE")
            data = api.upload(args.kind, args.id, args.video or args.poster, "video" if args.video else "poster")
        else:
            if any((args.kind, args.id, args.video, args.poster, args.meta)):
                parser.error("use --json or --input for a tool call")
            raw = args.json if args.json is not None else "{}"
            if args.input is not None:
                raw = sys.stdin.read() if args.input == "-" else Path(args.input).read_text(encoding="utf-8")
            data = api.call(args.action, **_object(raw))
        print(json.dumps({"ok": True, "data": data}, ensure_ascii=False))
        return 0
    except KahaniError as error:
        print(json.dumps({"ok": False, "error": error.code, "detail": error.detail, "status": error.status}), file=sys.stderr)
    except (ValueError, OSError, TypeError):
        print(json.dumps({"ok": False, "error": "invalid_input", "detail": "Check input JSON and local files."}), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
