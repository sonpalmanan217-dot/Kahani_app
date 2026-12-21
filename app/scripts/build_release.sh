#!/usr/bin/env bash
# One-command store build for Kahani.
#
#   ./scripts/build_release.sh            # Android App Bundle + iOS .ipa
#   ./scripts/build_release.sh android    # Android only (app-release.aab for Play)
#   ./scripts/build_release.sh ios        # iOS only (.ipa for App Store Connect)
#
# Options:
#   --check                  run every check, build nothing
#   --no-obfuscate           skip Dart obfuscation (default: --obfuscate with
#                            symbols kept in build/debug-info/<platform>)
#
# Config: config/prod.json (git-ignored; start from config/prod.example.json).
# KAHANI_CONFIG=/path/to/other.json points at another file (e.g. to test the checks).
#
# This source tree ships free on both platforms. Reject monetization and
# demo settings, missing release values and missing Android upload keys.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Resolve KAHANI_CONFIG against the caller's directory before cd'ing into app/.
if [[ -n "${KAHANI_CONFIG:-}" ]]; then
  case "$KAHANI_CONFIG" in
    /*) CONFIG="$KAHANI_CONFIG" ;;
    *) CONFIG="$PWD/$KAHANI_CONFIG" ;;
  esac
else
  CONFIG="$APP_DIR/config/prod.json"
fi

cd "$APP_DIR"

TARGET=all
CHECK_ONLY=0
OBFUSCATE=1
for arg in "$@"; do
  case "$arg" in
    android | ios | all) TARGET="$arg" ;;
    --check) CHECK_ONLY=1 ;;
    --no-obfuscate) OBFUSCATE=0 ;;
    -h | --help)
      sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg (use android, ios, or nothing for both; --help)" >&2
      exit 2
      ;;
  esac
done

BUILD_ANDROID=0
BUILD_IOS=0
[[ "$TARGET" == all || "$TARGET" == android ]] && BUILD_ANDROID=1
[[ "$TARGET" == all || "$TARGET" == ios ]] && BUILD_IOS=1

ERRORS=()
WARNINGS=()
err() { ERRORS+=("$1"); }
warn() { WARNINGS+=("$1"); }

# ------------------------------------------------------------------ config file
if [[ ! -f "$CONFIG" ]]; then
  echo "REFUSED: config file not found: $CONFIG" >&2
  echo "  cp config/prod.example.json config/prod.json   # then replace every <...> value" >&2
  echo "  (or point KAHANI_CONFIG at another file)" >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "REFUSED: python3 is needed to read $CONFIG (macOS: xcode-select --install)." >&2
  exit 1
fi

# The JSON checks. Prints one "ERROR: ..." / "WARN: ..." per line.
# (Read into a variable first: bash 3.2 cannot parse a heredoc inside $(...).)
PY_CHECKS=""
IFS= read -r -d '' PY_CHECKS <<'PY' || true
import base64, json, re, sys

path = sys.argv[1]

def out(kind, msg):
    print(f"{kind}: {msg}")

try:
    with open(path, encoding="utf-8") as f:
        raw = json.load(f)
except Exception as e:  # noqa: BLE001
    out("ERROR", f"{path} is not valid JSON: {e}")
    sys.exit(0)
if not isinstance(raw, dict):
    out("ERROR", f"{path} must be a JSON object of KEY: value pairs")
    sys.exit(0)

cfg = {}
for k, v in raw.items():
    if k.startswith("_"):
        continue  # _README / _comment_* documentation keys
    if isinstance(v, (dict, list)) or v is None:
        out("ERROR", f"{k} must be a string, number or boolean")
        continue
    cfg[k] = (str(v).lower() if isinstance(v, bool) else str(v)).strip()

def val(k):
    return cfg.get(k, "")

# 1. Placeholders: any <...> left from prod.example.json.
for k, v in cfg.items():
    if re.search(r"<[^<>]*>", v) or (v.startswith("<") and v.endswith(">")):
        out("ERROR", f"{k} still has a placeholder")

placeholder = lambda k: bool(re.search(r"<[^<>]*>", val(k)))

# 1b. Example text left behind after the <...> brackets were removed.
EXAMPLES = ["/.../", "...", "you@gmail.com", "abcd.supabase.co", "<account>", "<name>", "xxxxxxxx", "yyyyyyyy"]
for k, v in cfg.items():
    low = v.lower()
    if v and not placeholder(k) and any(x.lower() in low for x in EXAMPLES):
        out("ERROR", f"{k} still has example text from prod.example.json")

# Keep the offline limit and documented behavior consistent.
for k in ["OTP_LENGTH", "FREE_DOWNLOAD_LIMIT", "OFFLINE_GRACE_DAYS"]:
    if val(k) and not re.fullmatch(r"\d+", val(k)):
        out("ERROR", f"{k} must be a whole number, got: {val(k)} (the app would silently use its default)")
    elif val(k) and int(val(k)) <= 0:
        out("ERROR", f"{k} must be positive")
if val("FREE_DOWNLOAD_LIMIT") not in ("", "5"):
    out("ERROR", "FREE_DOWNLOAD_LIMIT must match the five downloads in the store and legal drafts")

# 2. Required values.
for k in ["SUPABASE_URL", "MEDIA_BASE_URL", "TERMS_URL", "PRIVACY_URL", "SUPPORT_EMAIL", "SHARE_BASE_URL"]:
    if not val(k):
        out("ERROR", f"{k} is empty (required for a store build)")
# The app reads SUPABASE_PUBLISHABLE_KEY, else the old name SUPABASE_ANON_KEY (lib/config.dart).
if not val("SUPABASE_PUBLISHABLE_KEY") and not val("SUPABASE_ANON_KEY"):
    out("ERROR", "SUPABASE_PUBLISHABLE_KEY is empty (required for a store build): Supabase > Project Settings > API Keys > Publishable key")

for k in ["SUPABASE_URL", "MEDIA_BASE_URL", "TERMS_URL", "PRIVACY_URL", "SHARE_BASE_URL", "FUNCTIONS_URL", "APP_STORE_URL"]:
    v = val(k)
    if v and not placeholder(k):
        if not re.match(r"^https://[^/\s]+\.[^/\s]+", v):
            out("ERROR", f"{k} must be a full https:// address, got: {v}")
        elif "kahani.app" in v.lower():
            out("ERROR", f"{k} points at kahani.app, a domain Kahani does not own: {v}")
for k in ["MEDIA_BASE_URL", "SHARE_BASE_URL", "SUPABASE_URL", "FUNCTIONS_URL"]:
    if val(k).endswith("/"):
        out("WARN", f"{k} ends with '/': drop the trailing slash")

if val("SUPPORT_EMAIL") and not placeholder("SUPPORT_EMAIL") and not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", val("SUPPORT_EMAIL")):
    out("ERROR", f"SUPPORT_EMAIL is not an e-mail address: {val('SUPPORT_EMAIL')}")

# The key ships inside the app: the PUBLISHABLE key, never a secret / service_role key.
for kname in ["SUPABASE_PUBLISHABLE_KEY", "SUPABASE_ANON_KEY"]:
    key = val(kname)
    if key.startswith("sb_secret_"):
        out("ERROR", f"{kname} is a SECRET key (sb_secret_...). Use the publishable key (sb_publishable_...), and rotate the secret key if it was shared.")
    elif key.count(".") == 2 and key.startswith("eyJ"):
        try:
            part = key.split(".")[1]
            claims = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))
            if claims.get("role") == "service_role":
                out("ERROR", f"{kname} is the service_role key! Use the publishable key (sb_publishable_...), and rotate the service_role key if it was shared.")
            else:
                out("WARN", f"{kname} is a legacy anon key (eyJ...): it stops working when Supabase retires legacy keys (2027). Use SUPABASE_PUBLISHABLE_KEY=sb_publishable_...")
        except Exception:  # noqa: BLE001
            pass
eff = val("SUPABASE_PUBLISHABLE_KEY") or val("SUPABASE_ANON_KEY")
if eff and not placeholder("SUPABASE_PUBLISHABLE_KEY") and not eff.startswith(("sb_publishable_", "sb_secret_", "eyJ")):
    out("WARN", "SUPABASE_PUBLISHABLE_KEY does not look like a Supabase publishable key (sb_publishable_...)")

# This build has no ad or billing plugins. Stale paid settings are an
# error so an operator cannot mistake this build for the paid version.
for key in ("ADS_ENABLED", "PREMIUM_ENABLED", "ALLOW_TEST_ADS", "ASK_IOS_TRACKING", "ALLOW_DEMO_FEED", "KAHANI_QA", "PHONE_LOGIN"):
    if val(key).lower() not in ("", "false"):
        out("ERROR", f"{key} must be false or absent for the free release")
for key, value in cfg.items():
    if key.upper().startswith(("ADMOB_", "REVENUECAT_")) and value:
        out("ERROR", f"Remove {key} from the free release configuration")
for file in ("pubspec.yaml", "pubspec.lock"):
    with open(file, encoding="utf-8") as f:
        if re.search(r"^\s*(google_mobile_ads|purchases_flutter|in_app_purchase)\s*:", f.read(), re.M):
            out("ERROR", f"An advertising or billing plugin is present in {file}")

if not val("GOOGLE_WEB_CLIENT_ID"):
    out("WARN", "GOOGLE_WEB_CLIENT_ID is empty: no Google sign-in in this build")
if not val("APP_STORE_URL"):
    out("WARN", "APP_STORE_URL is empty (fine for v1; set it once the App Store page exists)")
PY
CONFIG_REPORT="$(python3 -I -c "$PY_CHECKS" "$CONFIG")"

while IFS= read -r line; do
  case "$line" in
    ERROR:*) err "${line#ERROR: }" ;;
    WARN:*) warn "${line#WARN: }" ;;
  esac
done <<<"$CONFIG_REPORT"

# ------------------------------------------------------------------ Android signing
# Prints the value of KEY from a .properties file ('' when absent).
prop() {
  [[ -f "$2" ]] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*[=:][[:space:]]*//p" "$2" | tail -n 1 | sed 's/[[:space:]]*$//'
}

if [[ $BUILD_ANDROID == 1 ]]; then
  KEY_PROPS="android/key.properties"
  if [[ ! -f "$KEY_PROPS" ]]; then
    err "android/key.properties is missing. Configure the existing Play upload key or set one up for a new app. See docs/store/independent-audit/owner-checklist.md."
  else
    for k in storeFile storePassword keyAlias keyPassword; do
      [[ -n "$(prop "$k" "$KEY_PROPS")" ]] || err "android/key.properties has no $k"
    done
    store="$(prop storeFile "$KEY_PROPS")"
    if [[ -n "$store" ]]; then
      case "$store" in
        "~/"*) store_path="$HOME/${store#"~/"}" ;;
        /*) store_path="$store" ;;
        *) store_path="android/$store" ;; # relative to android/, like build.gradle.kts
      esac
      [[ -f "$store_path" ]] || err "storeFile not found: $store_path (key.properties storeFile: absolute path recommended)"
    fi
  fi

  manifest=android/app/src/main/AndroidManifest.xml
  for permission in com.android.vending.BILLING com.google.android.gms.permission.AD_ID android.permission.ACCESS_ADSERVICES_AD_ID android.permission.ACCESS_ADSERVICES_TOPICS android.permission.ACCESS_ADSERVICES_ATTRIBUTION; do
    grep -Fq "android:name=\"$permission\" tools:node=\"remove\"" "$manifest" || err "Keep $permission removed in the free Android build."
  done
  if grep -Fq 'com.google.android.gms.ads.APPLICATION_ID' "$manifest"; then
    err "Remove AdMob metadata from the Android manifest."
  fi
fi

# ------------------------------------------------------------------ iOS free build + sign-in
if [[ $BUILD_IOS == 1 ]]; then
  [[ "$(uname -s)" == Darwin ]] || err "iOS builds need macOS with Xcode."
  if [[ ! -f ios/Runner/PrivacyInfo.xcprivacy ]] || ! grep -Fq 'PrivacyInfo.xcprivacy in Resources' ios/Runner.xcodeproj/project.pbxproj; then
    err "Include the Kahani privacy manifest in the Runner target."
  fi
  if grep -Eq '<key>(GADApplicationIdentifier|SKAdNetworkItems|NSUserTrackingUsageDescription)</key>' ios/Runner/Info.plist; then
    err "Remove advertising and tracking settings from the free iOS build."
  fi
  if grep -q "placeholder" ios/Flutter/Google.xcconfig 2>/dev/null && [[ ! -f ios/Flutter/Google.local.xcconfig ]]; then
    warn "ios/Flutter/Google.xcconfig still has placeholder iOS client ids: Google sign-in stays hidden on iPhone."
  fi
fi

# ------------------------------------------------------------------ verdict
echo "Kahani release build: free target=$TARGET  config=$CONFIG  version=$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml)"
if ((${#WARNINGS[@]})); then
  for w in "${WARNINGS[@]}"; do echo "  warning: $w"; done
fi
if ((${#ERRORS[@]})); then
  echo "REFUSED: fix these first (${#ERRORS[@]}):" >&2
  for e in "${ERRORS[@]}"; do echo "  - $e" >&2; done
  exit 1
fi
echo "All checks passed."
if [[ $CHECK_ONLY == 1 ]]; then
  echo "--check: nothing built."
  exit 0
fi

command -v flutter >/dev/null 2>&1 || {
  echo "REFUSED: flutter is not on PATH." >&2
  exit 1
}

obf_args() {
  if [[ $OBFUSCATE == 1 ]]; then
    echo "--obfuscate --split-debug-info=build/debug-info/$1"
  fi
}

verify_args() {
  if [[ $OBFUSCATE == 1 ]]; then
    echo "--require-obfuscation"
  fi
}

if [[ $BUILD_ANDROID == 1 ]]; then
  echo
  echo "==> Android App Bundle"
  # shellcheck disable=SC2046
  flutter build appbundle --release --dart-define-from-file="$CONFIG" $(obf_args android)
  echo
  # shellcheck disable=SC2046
  python3 -I "$SCRIPT_DIR/verify_free_build.py" $(verify_args) "$APP_DIR/build/app/outputs/bundle/release/app-release.aab"
  echo "Android bundle: $APP_DIR/build/app/outputs/bundle/release/app-release.aab"
  echo "  Upload it in Play Console > Testing > Closed testing > Create release."
  if [[ $OBFUSCATE == 1 ]]; then
    echo "  Keep build/debug-info/android (Dart symbols, to read crash stack traces) for this version."
  fi
fi

if [[ $BUILD_IOS == 1 ]]; then
  echo
  echo "==> iOS .ipa"
  stamp="$(mktemp "${TMPDIR:-/tmp}/kahani-ipa.XXXXXX")"
  trap 'rm -f "$stamp"' EXIT
  # shellcheck disable=SC2046
  if flutter build ipa --release --dart-define-from-file="$CONFIG" $(obf_args ios); then
    echo
    # A prior export must never satisfy this build's verification.
    fresh=()
    for ipa in "$APP_DIR"/build/ios/ipa/*.ipa; do
      if [[ -f "$ipa" && "$ipa" -nt "$stamp" ]]; then fresh+=("$ipa"); fi
    done
    if [[ ${#fresh[@]} -ne 1 ]]; then
      echo "REFUSED: expected one newly exported IPA. Verify the Xcode export and build/ios/ipa/." >&2
      exit 1
    fi
    # shellcheck disable=SC2046
    python3 -I "$SCRIPT_DIR/verify_free_build.py" $(verify_args) "${fresh[0]}"
    echo "iOS archive: $APP_DIR/build/ios/archive/Runner.xcarchive"
    echo "iOS ipa:     ${fresh[0]}"
    echo "  Upload with Transporter, or open the .xcarchive in Xcode > Organizer > Distribute App."
  else
    echo >&2
    echo "flutter build ipa failed. Usually no Apple Team / signing is set up for Runner." >&2
    echo "Do this instead:" >&2
    echo "  1. flutter build ios --release --config-only --dart-define-from-file=\"$CONFIG\" $(obf_args ios)" >&2
    echo "     (writes the prod values and DART_OBFUSCATION into ios/Flutter/Generated.xcconfig;" >&2
    echo "     Xcode uses them. Run it again right before every Product > Archive.)" >&2
    echo "  2. open ios/Runner.xcworkspace > Runner > Signing & Capabilities > choose your Team" >&2
    echo "  3. Product > Archive > Distribute App > App Store Connect" >&2
    exit 1
  fi
  if [[ $OBFUSCATE == 1 ]]; then
    echo "  Keep build/debug-info/ios (Dart symbols) for this version."
  fi
fi
echo
echo "Done."
