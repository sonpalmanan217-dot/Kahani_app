#!/bin/bash
# Offline regressions. Provider and backend responses are simulated.
set -eu
audit="$(cd "$(dirname "$0")" && pwd)"
cd "$audit/../../../app"
flutter test --no-pub -r expanded \
  test/privacy_review test/catalog_states_test.dart test/store_compliance_test.dart \
  test/sign_in_flow_test.dart test/social_sign_in_test.dart \
  test/install_handoff_test.dart test/premium_off_test.dart test/free_launch_test.dart
