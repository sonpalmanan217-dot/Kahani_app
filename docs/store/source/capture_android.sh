#!/bin/bash
# Android twin of capture_ios.sh: runs integration_test/store_tour_test.dart on an
# emulator (1080x1920 skin) and saves an adb screenshot for every "SHOT:<name>".
# Usage: capture_android.sh <device-id e.g. emulator-5554> <out-dir>
set -u
DEV="$1"; OUT="$2"; mkdir -p "$OUT"
ADB=~/Library/Android/sdk/platform-tools/adb
cd "$(dirname "$0")/../../../app"
"$ADB" -s "$DEV" shell settings put global sysui_demo_allowed 1
for c in "enter" "clock -e hhmm 0941" "battery -e level 100 -e plugged false" \
         "network -e wifi show -e level 4 -e fully true" "network -e mobile hide" \
         "notifications -e visible false"; do
  "$ADB" -s "$DEV" shell am broadcast -a com.android.systemui.demo -e command $c >/dev/null
done
flutter test integration_test/store_tour_test.dart -d "$DEV" \
  --dart-define-from-file=config/prod.json --dart-define=KAHANI_STORE_CAPTURE=true 2>&1 |
while IFS= read -r line; do
  echo "$line"
  case "$line" in
    *SHOT:*) name="${line##*SHOT:}"; name="${name//[^A-Za-z0-9_]/}"
             "$ADB" -s "$DEV" exec-out screencap -p > "$OUT/$name.png" && echo "  -> captured $name" ;;
  esac
done
