#!/usr/bin/env python3
"""Checks the store texts and legal pages before you paste or deploy them.

Run from the repo root:  python3 docs/store/check_store_texts.py
It prints one line per failed check and exits 1 if anything fails.

What it checks:
- every field in play-listing.md / appstore-listing.md fits its store limit, and the
  "(n/max)" count in its heading is the real length (Python len = Unicode code points);
- "Instagram" never appears in the app name, subtitle, Play short description,
  promotional text or keywords, and both descriptions carry the non-affiliation line;
- both descriptions say the stories are in Hindi; nothing claims "Hindi and English";
- neither listing advertises paid access or advertising;
- the local legal drafts and free launch forms are consistent;
- the owner docs include the Play production-day link change.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STORE = ROOT / "docs" / "store"
LEGAL = ROOT / "docs" / "legal"

DISCLAIMER = (
    "Kahani is an independent app. It is not affiliated with, endorsed by or sponsored by Instagram or Meta. "
    "Instagram is a trademark of Instagram, LLC."
)
LIMITS_PLAY = {"App name": 30, "Short description": 80, "Full description": 4000, "Release notes": 500}
LIMITS_IOS = {"App name": 30, "Subtitle": 30, "Promotional text": 170, "Description": 4000, "Keywords": 100}

failures: list[str] = []


def check(ok: bool, msg: str) -> None:
    if not ok:
        failures.append(msg)


def fields(md: str) -> dict[str, tuple[int | None, str]]:
    """'### Name (n/max)' or '### Name (n characters)' followed by a ```text block."""
    out: dict[str, tuple[int | None, str]] = {}
    pat = re.compile(r"^### ([^(\n]+?)(?: \((\d+)(?:/\d+| characters)\))?\n(.*?)```text\n(.*?)\n```", re.S | re.M)
    for m in pat.finditer(md):
        name, count, _, body = m.group(1).strip(), m.group(2), m.group(3), m.group(4)
        out[name] = (int(count) if count else None, body)
    return out


def check_counts(label: str, f: dict[str, tuple[int | None, str]], limits: dict[str, int]) -> None:
    for name, limit in limits.items():
        check(name in f, f"{label}: field '{name}' not found")
        if name not in f:
            continue
        count, body = f[name]
        check(len(body) <= limit, f"{label}: {name} is {len(body)} characters, limit {limit}")
        check(count is None or count == len(body), f"{label}: {name} heading says {count}, real length {len(body)}")
    for name, (count, body) in f.items():
        if name in limits:
            continue
        check(count is None or count == len(body), f"{label}: {name} heading says {count}, real length {len(body)}")


def no_word(text: str, word: str) -> bool:
    return re.search(rf"\b{re.escape(word)}", text, re.I) is None


def main() -> int:
    play = fields((STORE / "play-listing.md").read_text(encoding="utf-8"))
    ios = fields((STORE / "appstore-listing.md").read_text(encoding="utf-8"))
    check_counts("play-listing.md", play, LIMITS_PLAY)
    check_counts("appstore-listing.md", ios, LIMITS_IOS)

    # Instagram: only in the full descriptions (factual mention + non-affiliation line).
    for label, f, short_fields in (
        ("play-listing.md", play, ["App name", "Short description", "Release notes"]),
        ("appstore-listing.md", ios, ["App name", "Subtitle", "Promotional text", "Keywords", "What's New"]),
    ):
        for name in short_fields:
            if name in f:
                check(no_word(f[name][1], "instagram"), f"{label}: '{name}' must not mention Instagram")
    play_desc = play.get("Full description", (None, ""))[1]
    ios_desc = ios.get("Description", (None, ""))[1]
    for label, desc in (("play-listing.md", play_desc), ("appstore-listing.md", ios_desc)):
        check(DISCLAIMER in desc, f"{label}: description lacks the non-affiliation line")
        check("told in Hindi" in desc, f"{label}: description must say the stories are told in Hindi")
        check(not re.search(r"hindi (and|or|&) english", desc, re.I), f"{label}: never claim Hindi and English")
        mentions = len(re.findall(r"instagram", desc.replace(DISCLAIMER, ""), re.I))
        check(mentions <= 1, f"{label}: description mentions Instagram {mentions} times outside the disclaimer (max 1)")

    for label, listing in (("play-listing.md", play), ("appstore-listing.md", ios)):
        text = "\n".join(body for _, body in listing.values()).lower()
        for word in ("premium", "subscription", "subscribe", "ad-free", "remove ads", "exclusive", "free trial",
                     "₹", "rewarded", "watch an ad", "supported by ads", "admob", "revenuecat", "in-app purchases"):
            check(word not in text, f"{label}: text contains '{word}'")
        check(not re.search(r"\bads?\b|\bK[0-9]{2,5}\b", text, re.I), f"{label}: advert or sample code in listing")

    check("©" not in ios.get("Copyright", (None, ""))[1], "appstore-listing.md: copyright must not contain ©")
    check("https://kahani.tracksync.tech/terms" in ios_desc, "appstore-listing.md: Terms link missing")

    # Every public document should match the signed builds.
    for page in ("privacy-policy.md", "terms-of-service.md", "support.md", "delete-account.md"):
        text = (LEGAL / page).read_text(encoding="utf-8")
        for bad in ("Google Play Billing", "mild horror", "original fiction", "Google Sites", "gmail.com", "workers.dev",
                    "RevenueCat", "AdMob", "Premium", "ad preferences", "rewarded ads"):
            check(bad.lower() not in text.lower(), f"docs/legal/{page}: contains '{bad}'")
        check(re.search(r"\[[A-Z_]{4,}\]", text) is None, f"docs/legal/{page}: unfilled [PLACEHOLDER]")

        if page != "delete-account.md":
            check("free to watch" in text.lower() and "no ads" in text.lower(), f"{page}: free wording missing")

    forms = (STORE / "forms.md").read_text(encoding="utf-8")
    check('PLAY_LIVE = "true"' in forms, "forms.md: specify how to update the Play link after publication")
    check("Contains ads" in forms and "Advertising ID" in forms, "forms.md: ad declarations missing")
    check("13–15" in forms and "16–17" in forms and "18+" in forms, "forms.md: check the intended audience")

    for f in failures:
        print("FAIL:", f)
    print(f"{'FAILED' if failures else 'OK'}: {len(failures)} problem(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
