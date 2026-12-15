# Running Kahani on iPhone (and the iOS Simulator)

The free project uses the Kahani URL scheme, Sign in with Apple, the screen-recording privacy overlay and a Google sign-in configuration with placeholders. No advertising, tracking prompt or purchase SDK is required.

## 1. Check the development machine

Allow space for Xcode, the iPhone simulator runtime, derived data and release archives. Preserve existing project data, signing identities and previous archives.

## 2. Install Xcode (about 1 hour)

1. Open the **App Store** > search **Xcode** > Get (sign in with your Apple ID).
2. When it's installed, open Terminal and run:
   ```
   sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   xcodebuild -downloadPlatform iOS
   ```
   (the last line downloads the iPhone simulator, about 8 GB)
3. CocoaPods is already installed (`pod --version` shows it).
4. Check: `flutter doctor` shows a green tick for Xcode.

## 3. Run on the iPhone Simulator (no Apple Developer account needed)

```
open -a Simulator
cd ~/Downloads/kahani-app/app
flutter run
```
Allow extra time for Flutter dependencies and the first Xcode build.

## 4. Check a signed iPhone build

Use the correct Apple developer team and registered `tech.tracksync.kahani` identity in `app/ios/Runner.xcworkspace`. Keep the Sign in with Apple entitlement. Test a development build on a provisioned phone and the distribution build on TestFlight after upload approval. Do not replace the bundle identifier to resolve a signing error.

## 4b. Google / Apple sign-in on iPhone

- Without a backend (demo build) both buttons simulate a signed-in "Demo viewer", so
  the flow works on the Simulator with no setup.
- For Google sign-in, set up the matching values in your private `app/ios/Flutter/Google.local.xcconfig`
  (`GOOGLE_IOS_CLIENT_ID`, `GOOGLE_REVERSED_CLIENT_ID`; the only place for the iOS id, the app
  reads it from Info.plist) and run with `--dart-define=GOOGLE_WEB_CLIENT_ID=…`
  (or `--dart-define-from-file=config/prod.json`). While either value is a placeholder, or the
  two do not match, the iPhone does not offer Google (the Google SDK would otherwise crash on a
  missing URL scheme).
- Enable Sign in with Apple for the correct team and App ID. Test revocation when deleting an account.

## 5. App Store

Follow the [free release checklist](store/independent-audit/owner-checklist.md). Run `bash app/scripts/build_release.sh ios --check` from the repository root, then use the release script for the signed package. Review the privacy report for the archive before testing the exported build on a phone.
