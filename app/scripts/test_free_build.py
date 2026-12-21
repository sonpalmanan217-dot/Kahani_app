"""Offline regression tests for build_release.sh and verify_free_build.py."""
import json
import os
from pathlib import Path
import platform
import plistlib
import struct
import subprocess
import tempfile
import unittest
from zipfile import ZipFile

import verify_free_build as checker

APP = Path(__file__).resolve().parents[1]


def elf(align=16384, address=0, kind=1):
    blob = bytearray(64 + 56)
    blob[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<Q", blob, 32, 64)
    struct.pack_into("<HH", blob, 54, 56, 1)
    struct.pack_into("<IIQQQQQQ", blob, 64, kind, 0, 0, address, 0, 0, 0, align)
    return bytes(blob)


def android():
    return {"base/manifest/AndroidManifest.xml": b"android.permission.INTERNET",
            "base/lib/arm64-v8a/libapp.so": elf() + b"Watch the next part",
            "base/dex/classes.dex": b"com/kahani/kahani/MainActivity"}


def ios():
    prefix = "Payload/Runner.app/"
    return {prefix + "Info.plist": plistlib.dumps({"CFBundleName": "Kahani"}, fmt=plistlib.FMT_BINARY),
            prefix + "Runner": b"application",
            prefix + "Frameworks/App.framework/App": b"Watch the next part",
            prefix + "PrivacyInfo.xcprivacy": (APP / "ios/Runner/PrivacyInfo.xcprivacy").read_bytes()}


class FreeBuildTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.temp = Path(temporary.name)

    def check(self, files, require_obfuscation=False):
        path = self.temp / "build.zip"
        with ZipFile(path, "w") as archive:
            for name, data in files.items():
                archive.writestr(name, data)
        return checker.verify(path, require_obfuscation)

    def test_server_secret_in_any_file(self):
        for marker in checker.SECRETS:
            for name in ("base/assets/flutter_assets/assets/x.json", "base/lib/arm64-v8a/libapp.so",
                         "base/res/raw/a.bin"):
                for encoding in ("utf-8", "utf-16-le"):
                    files = android()
                    files[name] = files.get(name, b"") + marker.decode().encode(encoding)
                    self.assertTrue(any("secret" in item for item in self.check(files)), (marker, name))

    def test_unobfuscated_dart_only_when_required(self):
        for build, dart in ((android, "base/lib/arm64-v8a/libapp.so"),
                            (ios, "Payload/Runner.app/Frameworks/App.framework/App")):
            files = build()
            files[dart] += b"VideoTokenService"
            self.assertEqual(self.check(files), [])
            self.assertTrue(any("obfuscated" in item for item in self.check(files, require_obfuscation=True)))
            self.assertEqual(self.check(build(), require_obfuscation=True), [])

    def test_clean_bundle_and_ipa(self):
        self.assertEqual(self.check(android()), [])
        self.assertEqual(self.check(ios()), [])

    def test_incomplete_package_cannot_pass(self):
        for name in android():
            files = android()
            del files[name]
            self.assertTrue(self.check(files))

    def test_android_billing_and_ad_metadata_in_both_encodings(self):
        for marker in checker.PERMISSIONS + (b"com.google.android.gms.ads.APPLICATION_ID",):
            for encoding in ("utf-8", "utf-16-le"):
                files = android()
                files["base/manifest/AndroidManifest.xml"] += marker.decode().encode(encoding)
                self.assertTrue(self.check(files), (marker, encoding))

    def test_stale_plugin_in_secondary_dex(self):
        files = android()
        files["base/dex/classes4.dex"] = b"Lcom/android/billingclient/api/BillingClient;"
        self.assertTrue(self.check(files))

    def test_android_16k_pages_for_every_64_bit_library(self):
        for abi in ("arm64-v8a", "x86_64"):
            for blob in (elf(4096), elf(24576), elf(address=4096), elf(kind=0), elf()[:-1], b""):
                files = android()
                files[f"base/lib/{abi}/libthirdparty.so"] = blob
                self.assertTrue(any("16 KB" in item for item in self.check(files)))
            files = android()
            files[f"base/lib/{abi}/libthirdparty.so"] = elf(65536)
            self.assertEqual(self.check(files), [])

    def test_dart_offer_in_any_abi(self):
        for marker in checker.OFFER:
            files = android()
            files["base/lib/x86_64/libapp.so"] = elf() + marker
            self.assertTrue(self.check(files), marker)

    def test_stale_framework_or_resource(self):
        for name in ["RevenueCat.framework/RevenueCat", "GoogleMobileAds.bundle/version",
                     "UserMessagingPlatform.framework/Info.plist"]:
            files = ios()
            files["Payload/Runner.app/Frameworks/" + name] = b"stale"
            self.assertTrue(self.check(files), name)

    def test_tracking_or_ad_keys_in_binary_plist(self):
        for key in ("NSUserTrackingUsageDescription", "SKAdNetworkItems", "GADApplicationIdentifier"):
            files = ios()
            files["Payload/Runner.app/Info.plist"] = plistlib.dumps({key: "bad"}, fmt=plistlib.FMT_BINARY)
            self.assertTrue(self.check(files), key)

    def test_sdk_tracking_or_ad_purpose(self):
        for data in ({"NSPrivacyTracking": True}, {"NSPrivacyTrackingDomains": ["example.org"]},
                     {"NSPrivacyCollectedDataTypes": [{"NSPrivacyCollectedDataTypeTracking": True}]},
                     {"NSPrivacyCollectedDataTypes": [{"NSPrivacyCollectedDataTypePurposes": [
                         "NSPrivacyCollectedDataTypePurposeThirdPartyAdvertising"]}]}):
            files = ios()
            files["Payload/Runner.app/SDK.bundle/PrivacyInfo.xcprivacy"] = plistlib.dumps(data)
            self.assertTrue(self.check(files))

    def test_app_manifest_needs_both_reasons(self):
        files = ios()
        name = "Payload/Runner.app/PrivacyInfo.xcprivacy"
        info = plistlib.loads(files.pop(name))
        self.assertTrue(self.check(files))
        for i in range(2):
            manifest = {**info, "NSPrivacyAccessedAPITypes": [info["NSPrivacyAccessedAPITypes"][i]]}
            files[name] = plistlib.dumps(manifest)
            self.assertTrue(self.check(files))

    def test_app_directory_and_stale_runner(self):
        for name, data in ios().items():
            path = self.temp / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        app = self.temp / "Payload/Runner.app"
        self.assertEqual(checker.verify(app), [])
        (app / "Runner").write_bytes(b"old PurchasesHybridCommon")
        self.assertTrue(checker.verify(app))

    def release_check(self, **extra):
        config = {
            "SUPABASE_URL": "https://api.example.org",
            "MEDIA_BASE_URL": "https://media.example.org",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_fixture",
            "TERMS_URL": "https://example.org/terms",
            "PRIVACY_URL": "https://example.org/privacy",
            "SUPPORT_EMAIL": "test@example.org",
            "SHARE_BASE_URL": "https://example.org",
            "ADS_ENABLED": False,
            "PREMIUM_ENABLED": False,
            **extra,
        }
        path = self.temp / "config.json"
        path.write_text(json.dumps(config))
        return subprocess.run(["bash", str(APP / "scripts/build_release.sh"), "ios", "--check"],
                              env={**os.environ, "KAHANI_CONFIG": str(path)}, capture_output=True, text=True)

    @unittest.skipUnless(platform.system() == "Darwin", "iOS builds require macOS")
    def test_config_accepts_no_monetization_keys(self):
        result = self.release_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("nothing built", result.stdout)

    def test_config_rejects_stale_provider_and_test_settings_without_printing_ids(self):
        for key in ("PREMIUM_ENABLED", "ADS_ENABLED", "ASK_IOS_TRACKING", "ALLOW_TEST_ADS", "ALLOW_DEMO_FEED",
                    "KAHANI_QA", "PHONE_LOGIN", "REVENUECAT_IOS_KEY", "ADMOB_NATIVE_ANDROID", "FREE_DOWNLOAD_LIMIT"):
            value = "private_fixture" if key.startswith(("REVENUECAT", "ADMOB")) else ("8" if key == "FREE_DOWNLOAD_LIMIT" else True)
            result = self.release_check(**{key: value})
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(key, result.stderr)
            self.assertNotIn("private_fixture", result.stderr + result.stdout)


if __name__ == "__main__":
    unittest.main()
