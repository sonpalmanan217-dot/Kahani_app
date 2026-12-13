#!/usr/bin/env bash
# One-command store build for Kahani.
#
#   ./scripts/build_release.sh            # Android App Bundle + iOS .ipa
#   ./scripts/build_release.sh android    # Android only (app-release.aab for Play)
#   ./scripts/build_release.sh ios        # iOS only (.ipa for App Store Connect)
#
# Options:
#   --check                  run every check, build nothing
#   --allow-android-premium  allow a non-empty REVENUECAT_ANDROID_KEY (Android v1
#                            ships WITHOUT Premium; only for the public-release
#                            update after the 14-day closed test)
#   --no-obfuscate           skip Dart obfuscation (default: --obfuscate with
#                            symbols kept in build/debug-info/<platform>)
#
# Config: config/prod.json (git-ignored; start from config/prod.example.json).
# KAHANI_CONFIG=/path/to/other.json points at another file (e.g. to test the checks).
#
# It refuses to build while the config still has <...> placeholders, Google TEST
# ad ids, empty required values, ALLOW_TEST_ADS / ALLOW_DEMO_FEED = true, a
# RevenueCat Android key (Android v1 = no Premium), no RevenueCat iOS key for
# iOS, no Android upload key (android/key.properties) or AdMob app ids.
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
ALLOW_ANDROID_PREMIUM=0
OBFUSCATE=1
for arg in "$@"; do
  case "$arg" in
    android | ios | all) TARGET="$arg" ;;
    --check) CHECK_ONLY=1 ;;
    --allow-android-premium) ALLOW_ANDROID_PREMIUM=1 ;;
    --no-obfuscate) OBFUSCATE=0 ;;
    -h | --help)
      sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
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

GOOGLE_TEST_PUB="ca-app-pub-3940256099942544"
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

path, android, ios, allow_android_premium = sys.argv[1], sys.argv[2] == "1", sys.argv[3] == "1", sys.argv[4] == "1"
TEST_PUB = "ca-app-pub-3940256099942544"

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
        out("ERROR", f"{k} still has a placeholder: {v}")

placeholder = lambda k: bool(re.search(r"<[^<>]*>", val(k)))

# 1b. Example text left behind after the <...> brackets were removed.
EXAMPLES = ["/.../", "...", "you@gmail.com", "abcd.supabase.co", "<account>", "<name>", "xxxxxxxx", "yyyyyyyy"]
for k, v in cfg.items():
    low = v.lower()
    if v and not placeholder(k) and any(x.lower() in low for x in EXAMPLES):
        out("ERROR", f"{k} still has example text from prod.example.json: {v}")

# 1c. Numbers. The store listings promise "one ad unlocks the next 3 parts"
# and "up to 5 downloads"; AD_UNLOCK_EPISODES must also match the Edge
# Function secret of the same name.
for k in ["OTP_LENGTH", "AD_UNLOCK_EPISODES", "INTERSTITIAL_EVERY", "INTERSTITIAL_GAP_MINUTES",
          "SHORTS_NATIVE_AD_EVERY", "FREE_DOWNLOAD_LIMIT", "OFFLINE_GRACE_DAYS"]:
    if val(k) and not re.fullmatch(r"\d+", val(k)):
        out("ERROR", f"{k} must be a whole number, got: {val(k)} (the app would silently use its default)")
if val("AD_UNLOCK_EPISODES") not in ("", "3"):
    out("ERROR", f"AD_UNLOCK_EPISODES is {val('AD_UNLOCK_EPISODES')}, but the store listings say one ad unlocks 3 parts (docs/store/*.md). Change both, and the Edge Function secret.")
if val("FREE_DOWNLOAD_LIMIT") not in ("", "5"):
    out("WARN", f"FREE_DOWNLOAD_LIMIT is {val('FREE_DOWNLOAD_LIMIT')}: the store listings say up to 5 downloads")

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

# 3. Release safety switches.
for k in ["ALLOW_TEST_ADS", "ALLOW_DEMO_FEED"]:
    if val(k).lower() in ("true", "1", "yes"):
        out("ERROR", f"{k} is {val(k)}: must be false (or absent) in a store build")
if val("ADS_ENABLED").lower() == "false":
    out("WARN", "ADS_ENABLED is false: this build shows no ads (and earns nothing from them)")

# 4. AdMob unit ids: real ids for each platform being built; never Google's test ids.
for k, v in cfg.items():
    if k.startswith("ADMOB_") and v.startswith(TEST_PUB):
        out("ERROR", f"{k} is a Google TEST ad unit ({v})")
units = ["INTERSTITIAL", "REWARDED", "NATIVE", "BANNER"]
for plat, on in (("ANDROID", android), ("IOS", ios)):
    if not on:
        continue
    for u in units:
        k = f"ADMOB_{u}_{plat}"
        v = val(k)
        if not v:
            out("ERROR", f"{k} is empty (the app would fall back to Google's TEST unit and earn nothing)")
        elif not placeholder(k) and not re.match(r"^ca-app-pub-\d+/\d+$", v):
            out("ERROR", f"{k} does not look like an ad UNIT id (ca-app-pub-<digits>/<digits>): {v}")

# 5. Premium: Android v1 without, iPhone v1 with.
rc_android, rc_ios = val("REVENUECAT_ANDROID_KEY"), val("REVENUECAT_IOS_KEY")
if android and rc_android:
    if allow_android_premium:
        out("WARN", "REVENUECAT_ANDROID_KEY is set and --allow-android-premium given: this Android build SELLS Premium")
        if not rc_android.startswith("goog_"):
            out("ERROR", f"REVENUECAT_ANDROID_KEY should start with goog_ (got {rc_android[:8]}...)")
    else:
        out("ERROR", "REVENUECAT_ANDROID_KEY is set, but Android v1 ships WITHOUT Premium. "
                     "Empty it, or pass --allow-android-premium (public-release update after the 14-day closed test).")
if ios:
    if not rc_ios:
        out("ERROR", "REVENUECAT_IOS_KEY is empty: iPhone v1 ships WITH Premium (RevenueCat > API keys > appl_...)")
    elif not placeholder("REVENUECAT_IOS_KEY") and not rc_ios.startswith("appl_"):
        out("ERROR", f"REVENUECAT_IOS_KEY should start with appl_ (got {rc_ios[:8]}...)")
    if val("PREMIUM_ENABLED").lower() == "false":
        out("ERROR", "PREMIUM_ENABLED is false, but iPhone v1 ships WITH Premium")

if not val("GOOGLE_WEB_CLIENT_ID"):
    out("WARN", "GOOGLE_WEB_CLIENT_ID is empty: no Google sign-in in this build")
if not val("APP_STORE_URL"):
    out("WARN", "APP_STORE_URL is empty (fine for v1; set it once the App Store page exists)")
PY
CONFIG_REPORT="$(python3 -I -c "$PY_CHECKS" "$CONFIG" "$BUILD_ANDROID" "$BUILD_IOS" "$ALLOW_ANDROID_PREMIUM")"

while IFS= read -r line; do
  case "$line" in
    ERROR:*) err "${line#ERROR: }" ;;
    WARN:*) warn "${line#WARN: }" ;;
  esac
done <<<"$CONFIG_REPORT"

# ------------------------------------------------------------------ Android signing + AdMob app id
# Prints the value of KEY from a .properties file ('' when absent).
prop() {
  [[ -f "$2" ]] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*[=:][[:space:]]*//p" "$2" | tail -n 1 | sed 's/[[:space:]]*$//'
}

if [[ $BUILD_ANDROID == 1 ]]; then
  KEY_PROPS="android/key.properties"
  if [[ ! -f "$KEY_PROPS" ]]; then
    err "android/key.properties is missing (Android upload key). Create the keystore with keytool and the file with storeFile, storePassword, keyAlias, keyPassword: docs/SUBMIT_TODAY.md step 10."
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

  # Billing permission vs Premium: Android v1 removes it (AndroidManifest.xml).
  if grep -q 'com.android.vending.BILLING" tools:node="remove"' android/app/src/main/AndroidManifest.xml; then
    [[ $ALLOW_ANDROID_PREMIUM == 0 ]] || err "--allow-android-premium, but android/app/src/main/AndroidManifest.xml still removes com.android.vending.BILLING: delete that line so Play Billing works."
  else
    [[ $ALLOW_ANDROID_PREMIUM == 1 ]] || err "AndroidManifest.xml no longer removes com.android.vending.BILLING, but this Android build has no Premium: put the tools:node=\"remove\" line back (or pass --allow-android-premium)."
  fi

  admob_app="$(prop ADMOB_APP_ID android/gradle.properties)"
  [[ -n "$admob_app" ]] || admob_app="$(prop ADMOB_APP_ID "$HOME/.gradle/gradle.properties")"
  if [[ -z "$admob_app" ]]; then
    err "ADMOB_APP_ID is missing from android/gradle.properties. Add the line: ADMOB_APP_ID=ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY (AdMob > Apps > Kahani (Android) > App settings > App ID)."
  elif [[ "$admob_app" == "$GOOGLE_TEST_PUB"* ]]; then
    err "ADMOB_APP_ID in android/gradle.properties is Google's TEST app id."
  elif [[ "$admob_app" != *"~"* ]]; then
    err "ADMOB_APP_ID=$admob_app is not an AdMob APP id (it contains ~, unit ids contain /)."
  fi
fi

# ------------------------------------------------------------------ iOS AdMob app id + Google sign-in
if [[ $BUILD_IOS == 1 ]]; then
  [[ "$(uname -s)" == Darwin ]] || err "iOS builds need macOS with Xcode."
  ios_admob="$(sed -n 's/^[[:space:]]*ADMOB_APP_ID[[:space:]]*=[[:space:]]*//p' ios/Flutter/AdMob.xcconfig 2>/dev/null | tail -n 1 | sed 's/[[:space:]]*$//')"
  if [[ -z "$ios_admob" ]]; then
    err "ios/Flutter/AdMob.xcconfig has no ADMOB_APP_ID line (GADApplicationIdentifier in Info.plist reads it)."
  elif [[ "$ios_admob" == "$GOOGLE_TEST_PUB"* ]]; then
    err "ios/Flutter/AdMob.xcconfig still has Google's TEST AdMob app id ($ios_admob). Set ADMOB_APP_ID = <your iOS app id ca-app-pub-...~...> there."
  elif [[ "$ios_admob" != *"~"* ]]; then
    err "ios/Flutter/AdMob.xcconfig ADMOB_APP_ID=$ios_admob is not an AdMob APP id (it contains ~)."
  fi
  if grep -q "placeholder" ios/Flutter/Google.xcconfig 2>/dev/null && [[ ! -f ios/Flutter/Google.local.xcconfig ]]; then
    warn "ios/Flutter/Google.xcconfig still has placeholder iOS client ids: Google sign-in stays hidden on iPhone."
  fi
fi

# ------------------------------------------------------------------ verdict
echo "Kahani release build: target=$TARGET  config=$CONFIG  version=$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml)"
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

if [[ $BUILD_ANDROID == 1 ]]; then
  echo
  echo "==> Android App Bundle"
  # shellcheck disable=SC2046
  flutter build appbundle --release --dart-define-from-file="$CONFIG" $(obf_args android)
  echo
  echo "Android bundle: $APP_DIR/build/app/outputs/bundle/release/app-release.aab"
  echo "  Upload it in Play Console > Testing > Closed testing > Create release."
  if [[ $OBFUSCATE == 1 ]]; then
    echo "  Keep build/debug-info/android (Dart symbols, to read crash stack traces) for this version."
  fi
fi

if [[ $BUILD_IOS == 1 ]]; then
  echo
  echo "==> iOS .ipa"
  # shellcheck disable=SC2046
  if flutter build ipa --release --dart-define-from-file="$CONFIG" $(obf_args ios); then
    echo
    echo "iOS archive: $APP_DIR/build/ios/archive/Runner.xcarchive"
    echo "iOS ipa:     $(ls "$APP_DIR"/build/ios/ipa/*.ipa 2>/dev/null | head -n 1 || echo "$APP_DIR/build/ios/ipa/")"
    echo "  Upload with Transporter, or open the .xcarchive in Xcode > Organizer > Distribute App."
  else
    echo >&2
    echo "flutter build ipa failed. Usually no Apple Team / signing is set up for Runner." >&2
    echo "Do this instead:" >&2
    echo "  1. flutter build ios --release --config-only --dart-define-from-file=\"$CONFIG\"" >&2
    echo "     (writes the prod values into ios/Flutter/Generated.xcconfig; Xcode uses them)" >&2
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
