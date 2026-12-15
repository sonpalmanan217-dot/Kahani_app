#!/bin/bash
# Six representative configurations. To exercise the full matrix, run
# flutter test --no-pub test/responsive_matrix_test.dart from app/.
set -eu
audit="$(cd "$(dirname "$0")" && pwd)"
cd "$audit/../../../app"
output="${QA_OUTPUT_DIR:-$PWD/build/store-audit}"
export LAYOUT_SHOTS="${LAYOUT_SHOTS:-$output/screens}"
mkdir -p "$LAYOUT_SHOTS"
flutter test --no-pub test/responsive_matrix_test.dart -r expanded \
  --name 'Dark Android|English (300x620.*2.0x|390x844.*1.0x|844x390.*2.0x)'
printf 'Screenshots written to %s\n' "$LAYOUT_SHOTS"
for theme in all light dark; do
  python3 -B "$audit/gallery.py" "$LAYOUT_SHOTS" "$theme" "$output"
done
