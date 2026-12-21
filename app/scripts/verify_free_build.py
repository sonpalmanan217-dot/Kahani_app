#!/usr/bin/env python3
"""Fail a free release if a stale ad SDK, purchase plugin or offer survived packaging,
if a server-side secret was compiled in, or (--require-obfuscation) if the Dart code
still carries readable class names."""
import argparse
import plistlib
import re
import struct
import sys
import zipfile
from pathlib import Path

# Verify the exported app, not the SDK cache. A Firebase SwiftPM dependency
# graph can include optional AdMob-related packages that were never linked.
SDK = (
    b"google_mobile_ads", b"GoogleMobileAds", b"UserMessagingPlatform",
    b"com/google/android/gms/ads/MobileAds", b"com/google/android/gms/ads/AdActivity",
    b"com.google.android.gms.ads.APPLICATION_ID", b"com/google/android/ump/",
    b"purchases_flutter", b"RevenueCat", b"PurchasesHybridCommon",
    b"com/android/billingclient/api/BillingClient", b"InAppPurchasePlugin",
)
PERMISSIONS = (
    b"com.google.android.gms.permission.AD_ID", b"android.permission.ACCESS_ADSERVICES_",
    b"com.android.vending.BILLING",
)
OFFER = (
    b"Watch one ad", b"Watch a short ad", b"Go Premium", b"Restore purchases",
    b"Premium exclusive", b"1 ad unlocks", b"ca-app-pub-", b"Get Premium",
    b"Watch without ads", b"Report an ad", b"Premium only", b"Activating Premium",
)

# Server-only secrets: never in any file of an app package, whatever the build.
SECRETS = (b"sb_secret_", b"service_role", b"SUPABASE_SERVICE_ROLE_KEY", b"MEDIA_TOKEN_SECRET")
# Readable Dart names that `--obfuscate` removes from libapp.so / App.framework/App.
DART_NAMES = (b"VideoTokenService", b"AuthService", b"OfflineKeyVault", b"package:kahani/")


def supports_16k_pages(data):
    """Check the ELF64 PT_LOAD headers of Android's little-endian 64-bit ABIs."""
    if len(data) < 64 or not data.startswith(b"\x7fELF\x02\x01"):
        return False
    offset, = struct.unpack_from("<Q", data, 32)
    stride, count = struct.unpack_from("<HH", data, 54)
    if offset < 64 or stride < 56 or offset + stride * count > len(data):
        return False
    seen_load = False
    for i in range(count):
        kind, _, file_offset, address, _, _, _, align = struct.unpack_from("<IIQQQQQQ", data, offset + stride * i)
        if kind != 1:  # PT_LOAD
            continue
        seen_load = True
        if align < 16384 or align & (align - 1) or (address - file_offset) % 16384:
            return False
    return seen_load


def check_entries(names, read, require_obfuscation=False):
    """Inspect binary manifests, selected code and resources without extracting archives."""
    issues = set()
    dart = native = manifest = ios = app_privacy = False
    for name in names:
        if name.endswith("/"):
            continue
        for marker in SDK:
            if marker.decode().lower() in name.lower():
                issues.add(f"Bundled {marker.decode()} resource")
        blob = read(name)
        for marker in SECRETS:
            if marker in blob or marker.decode().encode("utf-16-le") in blob:
                issues.add(f"{name} contains the server secret marker {marker.decode()}")
        if name.endswith("AndroidManifest.xml"):
            manifest = True
            data = read(name)
            for marker in PERMISSIONS + (b"com.google.android.gms.ads.APPLICATION_ID", b"com.google.android.gms.ads.AdActivity"):
                if marker in data or marker.decode().encode("utf-16-le") in data:
                    issues.add(f"Android manifest contains {marker.decode()}")
        if name.endswith(".app/Info.plist"):
            manifest = True
            ios = True
            info = plistlib.loads(read(name))
            for key in ("GADApplicationIdentifier", "SKAdNetworkItems", "NSUserTrackingUsageDescription"):
                if key in info:
                    issues.add(f"iPhone Info.plist contains {key}")
        if name.endswith(".xcprivacy"):
            privacy = plistlib.loads(read(name))
            if name.endswith(".app/PrivacyInfo.xcprivacy"):
                app_privacy = True
                reasons = {api["NSPrivacyAccessedAPIType"]: set(api["NSPrivacyAccessedAPITypeReasons"])
                           for api in privacy.get("NSPrivacyAccessedAPITypes", [])}
                for key, code in (("FileTimestamp", "C617.1"), ("UserDefaults", "CA92.1")):
                    if code not in reasons.get("NSPrivacyAccessedAPICategory" + key, set()):
                        issues.add(f"Missing first-party {key} reason {code}")
            if privacy.get("NSPrivacyTracking") or privacy.get("NSPrivacyTrackingDomains"):
                issues.add(f"{name} declares tracking")
            for item in privacy.get("NSPrivacyCollectedDataTypes", []):
                if (item.get("NSPrivacyCollectedDataTypeTracking") or
                    "NSPrivacyCollectedDataTypePurposeThirdPartyAdvertising" in
                        item.get("NSPrivacyCollectedDataTypePurposes", [])):
                    issues.add(f"{name} declares tracking or third-party advertising")
        is_dart = name.endswith(("/libapp.so", "/App.framework/App"))
        is_native = bool(re.search(r"(?:^|/)classes\d*\.dex$|\.app/Runner$", name))
        android64 = re.search(r"(?:^|/)lib/(?:arm64-v8a|x86_64)/[^/]+\.so$", name)
        if is_dart or is_native or android64:
            dart |= is_dart
            native |= is_native
            data = read(name)
            if android64 and not supports_16k_pages(data):
                issues.add(f"{name} lacks 16 KB ELF load alignment")
            for marker in SDK + (OFFER if is_dart else ()):
                if marker in data:
                    issues.add(f"{name} contains {marker.decode()}")
            if is_dart and require_obfuscation:
                for marker in DART_NAMES:
                    if marker in data:
                        issues.add(f"{name} is not obfuscated (contains {marker.decode()})")
    if ios and not app_privacy:
        issues.add("Missing app-level PrivacyInfo.xcprivacy")
    if not (dart and native and manifest):
        issues.add("Missing compiled Flutter code, native executable or main app manifest")
    return sorted(issues)


def verify(path, require_obfuscation=False):
    if path.is_dir() and path.suffix == ".app":
        names = [p.relative_to(path.parent).as_posix() for p in path.rglob("*") if p.is_file()]
        return check_entries(names, lambda n: (path.parent / n).read_bytes(), require_obfuscation)
    with zipfile.ZipFile(path) as archive:
        return check_entries(archive.namelist(), archive.read, require_obfuscation)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", nargs="+", type=Path, metavar="APK/AAB/APP/IPA")
    parser.add_argument("--require-obfuscation", action="store_true",
                        help="fail when the Dart code still has readable class names")
    args = parser.parse_args()
    failed = False
    for path in args.artifacts:
        try:
            problems = verify(path, args.require_obfuscation)
        except (OSError, ValueError, TypeError, KeyError, AttributeError, zipfile.BadZipFile, plistlib.InvalidFileException) as exc:
            problems = [str(exc)]
        if problems:
            failed = True
            for message in problems:
                print(f"BLOCK {path.name} — {message}", file=sys.stderr)
        else:
            print(f"PASS {path.name} — free package checks")
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
