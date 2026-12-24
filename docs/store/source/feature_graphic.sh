#!/bin/bash
# Renders docs/store/play_feature_graphic.png (1024x500) from feature_graphic.html.
# Usage: feature_graphic.sh <dir with ex-ki-shaadi-mein.jpg ayyappa.jpg aakhri-local.jpg>
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; repo="$here/../../.."
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$work/fonts"
cp "$here/feature_graphic.html" "$work/index.html"
cp "$repo/app/assets/brand/diya_mark.png" "$work/"
cp "$repo/app/assets/fonts/Poppins-SemiBold.ttf" "$repo/app/assets/fonts/NotoSansDevanagari-Bold.ttf" "$work/fonts/"
cp "$1/ex-ki-shaadi-mein.jpg" "$1/ayyappa.jpg" "$1/aakhri-local.jpg" "$work/"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars \
  --force-device-scale-factor=1 --window-size=1024,500 --screenshot="$work/out.png" "file://$work/index.html" >/dev/null 2>&1
python3 - "$work/out.png" "$repo/docs/store/play_feature_graphic.png" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")  # Play: 24-bit PNG/JPEG, no alpha
assert im.size == (1024, 500), im.size
im.save(sys.argv[2], optimize=True)
print("wrote", sys.argv[2], im.size)
PY
