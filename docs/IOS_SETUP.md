# Running Kahani on iPhone (and the iOS Simulator)

The iOS project is already configured: deep links (`kahani://`), background audio mode,
AdMob app id (Google's TEST id until you change it), ATT/tracking text, SKAdNetwork ids,
screen-recording blur, iOS 15.0 minimum. What's missing is Apple's own tooling, which
needs your Apple ID, so you install it yourself.

## 1. Free up disk space (needed first)

Xcode needs about **40 GB**, plus about **8 GB** for an iPhone simulator.
Docker currently uses **79 GB** (`~/Library/Containers/com.docker.docker`).
If you don't use Docker: Docker menu > Troubleshoot > Uninstall. Otherwise run
`docker system prune -a --volumes` and lower its disk limit in Settings > Resources.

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
The first build takes 5-10 minutes (CocoaPods downloads the ad and purchase SDKs).

## 4. Run on your own iPhone (free Apple ID is enough for testing)

1. Plug the iPhone in with a cable, unlock it, tap **Trust This Computer**.
2. On the iPhone: Settings > Privacy & Security > **Developer Mode** > On (it restarts).
3. `open ~/Downloads/kahani-app/app/ios/Runner.xcworkspace` (Xcode opens).
4. Click **Runner** (left) > **Signing & Capabilities** > Team: **Add an Account…** (your Apple ID) > pick it.
   Change **Bundle Identifier** to something unique, e.g. `com.yourname.kahani`.
5. Back in Terminal: `cd ~/Downloads/kahani-app/app && flutter run` and pick your iPhone.
6. First time only, on the iPhone: Settings > General > VPN & Device Management > your Apple ID > **Trust**.

With a free Apple ID the app works for 7 days, then just run `flutter run` again.

## 5. App Store

Needs the Apple Developer Program ($99/year). Steps are in `docs/LAUNCH_CHECKLIST.md`
(iOS section): bundle id, icon, AdMob iOS app id in `app/ios/Flutter/AdMob.xcconfig`,
`flutter build ipa`, upload with Transporter, TestFlight, then review.
