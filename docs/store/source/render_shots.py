#!/usr/bin/env python3
"""Render App Store marketing screenshots from real iPhone captures.

Usage: render_shots.py <captures-dir> <out-dir> [apple|play]
Captures come from capture_ios.sh (1320x2868, iPhone 6.9"). Output: 24-bit RGB PNGs
at 1320x2868 (6.9") and 1206x2622 (6.3"). Headlines follow docs/store design spec:
no prices, rankings, "new/free", calls to action or other platforms' names.
"""
import json, os, shutil, subprocess, sys, tempfile, urllib.parse
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

SHOTS = [
    # (output name, capture file, headline line 1|accent line 2, Hindi line, glow tint, ticket)
    ("1_reel_code", "code.png", "Saw Part 1?|Part 2 is here.", "रील का कोड डालें, अगला भाग सामने।", "240,122,34,.50", "K107"),
    ("2_player", "play.png", "Big stories.|Short parts.", "हर भाग 2 मिनट से कम।", "214,76,96,.38", ""),
    ("3_home", "home.png", "Myth, mystery,|romance &amp; more", "हर मिज़ाज की एक कहानी।", "245,196,81,.36", ""),
    ("4_stories", "stories.png", "Swipe into|your next story", "पसंद आई? भाग 2 से आगे देखें।", "15,94,88,.55", ""),
]
SIZES = [(1320, 2868, "6.9in"), (1206, 2622, "6.3in")]
# Google Play (Android captures are 1080x1920, so the card is a little narrower to fit).
PLAY_SIZES = [(1080, 1920, "play")]
PLAY_CARD = "880"


def main(src, out, target="apple"):
    sizes = PLAY_SIZES if target == "play" else SIZES
    os.makedirs(out, exist_ok=True)
    work = tempfile.mkdtemp()
    try:
        shutil.copy(os.path.join(HERE, "shot.html"), os.path.join(work, "shot.html"))
        os.makedirs(os.path.join(work, "fonts"))
        for f in ("RozhaOne-Regular.ttf", "Poppins-Bold.ttf", "NotoSansDevanagari-SemiBold.ttf"):
            shutil.copy(os.path.join(REPO, "app/assets/fonts", f), os.path.join(work, "fonts", f))
        for name, cap, head, hi, tint, ticket in SHOTS:
            capture = Image.open(os.path.join(src, cap)).convert("RGB")
            capture.save(os.path.join(work, cap))
            ar = capture.height / capture.width
            for w, h, label in sizes:
                params = dict(w=w, h=h, img=cap, head=head, hi=hi, tint=tint, ar=f"{ar:.5f}")
                if target == "play":
                    params.update(cw=PLAY_CARD, cardTop="560")
                if ticket:
                    params["ticket"] = ticket
                url = "file://" + os.path.join(work, "shot.html") + "#" + urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
                tmp = os.path.join(work, f"{name}_{label}.png")
                subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                                f"--window-size={w},{h}", "--virtual-time-budget=4000", f"--screenshot={tmp}", url],
                               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                im = Image.open(tmp).convert("RGB")  # App Store: no alpha
                assert im.size == (w, h), (name, label, im.size)
                dst = os.path.join(out, label, f"{name}.png")
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                im.save(dst, optimize=True)
                print("wrote", os.path.relpath(dst, out), im.size)
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "apple")
