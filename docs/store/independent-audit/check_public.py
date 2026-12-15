"""Read-only Kahani v1 public checks. No credentials, writes or ad requests."""
import json
import re
import subprocess
import sys
from collections import Counter
from datetime import datetime, timezone
from html import unescape

SITE = "https://kahani.tracksync.tech"
FEED = "https://kahani-media.tracksync.tech/catalog/v1.json"


def fetch(url):
    result = subprocess.run(
        ["curl", "-q", "--silent", "--show-error", "--proto", "=https",
         "--location", "--max-time", "15", "--write-out", "\n%{http_code}", url],
        capture_output=True, check=True,
    )
    body, status = result.stdout.rsplit(b"\n", 1)
    if status != b"200":
        raise ValueError(f"HTTP {status.decode()}")
    return body.decode("utf-8")


def catalog_checks(data, now=None):
    now = now or datetime.now(timezone.utc)

    def released(row):
        try:
            date = datetime.fromisoformat(row["publish_at"].replace("Z", "+00:00"))
            return date.tzinfo is not None and date <= now
        except (KeyError, ValueError, TypeError, AttributeError):
            return False

    def unique(rows):
        ids = [r.get("id") for r in rows]
        return all(ids) and len(set(ids)) == len(ids)

    regular = {s["id"] for s in data["series"] if s.get("id") and not s.get("exclusive")}
    media = {"hls", "legacy"}
    episodes = data["episodes"]
    playable = [e for e in episodes if e.get("media") in media and e.get("id")
                and e.get("access") == "free" and e.get("series_id") in regular and released(e)]
    parts = {e["id"]: e["series_id"] for e in playable}
    series = set(parts.values())
    numbers = [(e["series_id"], e["episode_number"]) for e in playable]
    code_counts = Counter(str(e.get("app_code") or "").upper() for e in episodes)
    codes = [e["app_code"] for e in playable if re.fullmatch(r"K[0-9]{2,5}", e.get("app_code") or "")
             and code_counts[e["app_code"]] == 1]
    clips = [s for s in data["shorts"] if s.get("id") and s.get("media") in media and released(s)
             and s.get("series_id") in series
             and (not s.get("episode_id") or parts.get(s["episode_id"]) == s["series_id"])]
    print("Catalog timestamp", data.get("generated_at"))
    print("Counts", {k: len(data[k]) for k in ("genres", "series", "episodes", "shorts")})
    print("Review series candidates", sorted(series)[:5], "Free codes", codes[:5])
    return {
        "Free playback candidate on both stores": bool(playable),
        "Free reviewer code for current notes": bool(codes),
        "Every episode is released, free and points to an available series": len(episodes) == len(playable),
        "No exclusive series or empty series": len(series) == len(data["series"]),
        "Shorts in a regular series": bool(clips),
        "All Shorts link to a released story or part": len(clips) == len(data["shorts"]),
        "IDs and part numbers are unique": all(unique(data[k]) for k in ("series", "episodes", "shorts"))
        and len(set(numbers)) == len(numbers),
        "Published story codes are unique and valid": len(codes) == sum(bool(e.get("app_code")) for e in episodes),
    }


def disclosure_checks(page, html):
    # Check visible text even when a sentence contains emphasis or entities.
    visible = re.sub(r"(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1>", " ", html)
    body = " ".join(unescape(re.sub(r"<[^>]*>", " ", visible)).replace("**", "").lower().split())
    if page in {"terms", "privacy", "support"}:
        obsolete = r"\b(?:adults[- ]only|only for adults|18(?:\+| (?:or older|and (?:over|older))))"
        if not re.search(r"\b13 or older\b", body) or re.search(obsolete, body):
            yield f"Publish the teen and adult audience wording on /{page}"
        if "free to watch" not in body or "no ads" not in body or not re.search(r"\bno (?:ads or )?subscriptions\b", body):
            yield f"Publish the free viewing terms on /{page}"
    if re.search(r"\b(?:admob|revenuecat|premium|non-personali[sz]ed ads|ad preferences|manage subscriptions|"
                 r"watch (?:a |an )?(?:short )?ad|auto-renew|cancel (?:a |your )?subscription)\b", body):
        yield f"Remove superseded advertising or subscription wording from /{page}"
    if page == "privacy":
        if "off by default" not in body or "on by default" in body:
            yield "Update the live usage and crash consent wording on /privacy"
        if "does not automatically read" not in body or "clears the clipboard" in body:
            yield "Update the live iPhone handoff wording on /privacy"
    if page == "delete-account":
        if "also clears your local" not in body or "stay on the phone until" in body:
            yield "Update the local erasure wording on /delete-account"
    if page == "support" and ("off by default" not in body or "paste" not in body):
        yield "Update the opt-in and link instructions on /support"


def main():
    failed = []
    try:
        for label, ok in catalog_checks(json.loads(fetch(FEED))).items():
            if not ok:
                failed.append(label)
    except Exception as error:
        failed.append(f"Catalog unavailable or malformed ({error})")
    for page, markers in {
        "privacy": ["kahani", "guest", "iphone"],
        "terms": ["kahani", "agree"],
        "support": ["kahani", "hello@tracksync.dev"],
        "delete-account": ["delete my data", "support id", "hello@tracksync.dev"],
    }.items():
        try:
            body = fetch(f"{SITE}/{page}").lower()
            if not all(m in body for m in markers):
                failed.append(f"Review /{page} content, expected wording missing")
            else:
                print("Page reachable with basic markers", page)
            failed.extend(disclosure_checks(page, body))
        except Exception as error:
            failed.append(f"/{page} ({error})")
    try:
        if re.search(r"(?im)^disallow:\s*/\s*$", fetch(f"{SITE}/robots.txt")):
            print("WARN review crawler configuration for public pages")
    except Exception as error:
        print("WARN robots.txt", error)
    for name in (".well-known/assetlinks.json", ".well-known/apple-app-site-association"):
        try:
            json.loads(fetch(f"{SITE}/{name}"))
            print("Association document present, verify identities and paths", name)
        except Exception as error:
            print("WARN optional verified web links", name, error)
    for reason in failed:
        print("BLOCK", reason)
    print("These checks cover public metadata only. Verify playback, store setup and consent separately.")
    return int(bool(failed))


if __name__ == "__main__":
    sys.exit(main())
