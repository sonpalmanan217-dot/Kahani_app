#!/bin/bash
# Runs integration_test/store_tour_test.dart on an iOS simulator and saves a
# screenshot for every "SHOT:<name>" marker. Usage: capture_ios.sh <simulator-udid> <out-dir>
set -u
SIM="$1"; OUT="$2"; mkdir -p "$OUT"
cd "$(dirname "$0")/../../../app"
xcrun simctl status_bar "$SIM" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularMode active --cellularBars 4 --wifiBars 3
flutter test integration_test/store_tour_test.dart -d "$SIM" \
  --dart-define-from-file=config/prod.json --dart-define=KAHANI_STORE_CAPTURE=true 2>&1 |
while IFS= read -r line; do
  echo "$line"
  case "$line" in
    *SHOT:*) name="${line##*SHOT:}"; name="${name//[^A-Za-z0-9_]/}"
             xcrun simctl io "$SIM" screenshot "$OUT/$name.png" >/dev/null 2>&1 && echo "  -> captured $name" ;;
  esac
done
