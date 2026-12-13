// App Tracking Transparency is compiled in only with the KAHANI_ATT flag
// (Runner › Build Settings › Active Compilation Conditions). Kahani never asks
// (AppConfig.askIosTracking = false), and without the flag the binary does not
// reference ATTrackingManager, so App Store Connect does not ask for the
// NSUserTrackingUsageDescription text (ITMS-90683).
#if KAHANI_ATT
import AppTrackingTransparency
#endif
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KahaniPlatform") {
      let channel = FlutterMethodChannel(name: "kahani/platform", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler(AppDelegate.handlePlatformCall)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KahaniSecure") {
      let channel = FlutterMethodChannel(name: "kahani/secure", binaryMessenger: registrar.messenger())
      AppDelegate.secureChannel = channel
      channel.setMethodCallHandler(AppDelegate.handleSecureCall)
      // Screen recording / AirPlay mirroring started or stopped: Flutter
      // blurs the video and shows a message (lib/services/screen_security.dart).
      AppDelegate.captureObserver = NotificationCenter.default.addObserver(
        forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
      ) { _ in
        AppDelegate.secureChannel?.invokeMethod("capturedChanged", arguments: AppDelegate.isScreenCaptured())
      }
    }
  }

  private static var secureChannel: FlutterMethodChannel?
  private static var captureObserver: NSObjectProtocol?

  private static func isScreenCaptured() -> Bool {
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene, windowScene.screen.isCaptured { return true }
    }
    return false
  }

  /// lib/services/screen_security.dart. Screenshots cannot be blocked on iOS
  /// (the moving watermark covers that case); setSecure is a no-op here.
  private static func handleSecureCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isCaptured":
      result(isScreenCaptured())
    case "setSecure":
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// lib/services/platform_extras.dart
  private static func handlePlatformCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestTracking":
      #if KAHANI_ATT
      // App Tracking Transparency prompt (text: NSUserTrackingUsageDescription).
      if #available(iOS 14, *) {
        let current = ATTrackingManager.trackingAuthorizationStatus
        if current != .notDetermined {
          result(Int(current.rawValue))
          return
        }
        ATTrackingManager.requestTrackingAuthorization { status in
          DispatchQueue.main.async { result(Int(status.rawValue)) }
        }
      } else {
        result(3)  // authorized (pre-iOS 14 has no prompt)
      }
      #else
      result(0)  // notDetermined: ATT is not compiled into this build
      #endif
    case "excludeFromBackup":
      guard let path = call.arguments as? String else {
        result(false)
        return
      }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(true)
      } catch {
        result(false)
      }
    case "googleClientId":
      result(googleClientId())
    case "clipboardHasWebUrl":
      // lib/services/install_handoff.dart: true only when the clipboard holds
      // something that looks like a web link. detectPatterns never shows the
      // "Allow Paste" prompt (reading the value would), so organic installs
      // with ordinary copied text (an OTP, an address) never see it.
      if #available(iOS 14.0, *) {
        UIPasteboard.general.detectPatterns(for: [.probableWebURL]) { found in
          let hasUrl: Bool
          switch found {
          case .success(let patterns): hasUrl = patterns.contains(.probableWebURL)
          case .failure: hasUrl = false
          }
          DispatchQueue.main.async { result(hasUrl) }
        }
      } else {
        result(UIPasteboard.general.hasURLs || UIPasteboard.general.hasStrings)  // no paste prompt before iOS 14
      }
    case "hasFirebaseConfig":
      // lib/services/crash_reporting.dart: Firebase crashes at start-up without this file.
      result(Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// lib/services/platform_extras.dart googleIosClientId(): GIDClientID from
  /// Info.plist (ios/Flutter/Google.xcconfig), but only when it is a real id
  /// AND its reversed form is a registered URL scheme. Without that scheme
  /// the GoogleSignIn SDK raises an NSException (uncatchable from Swift) as
  /// soon as the sheet opens, so the app then hides Google instead.
  private static func googleClientId() -> String? {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let id = (info["GIDClientID"] as? String)?.trimmingCharacters(in: .whitespaces),
      id.hasSuffix(".apps.googleusercontent.com"), !id.contains("placeholder"), !id.contains("$(")
    else { return nil }
    let prefix = String(id.dropLast(".apps.googleusercontent.com".count))
    let reversed = "com.googleusercontent.apps.\(prefix)"
    let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
    let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
    return schemes.contains(reversed) ? id : nil
  }
}
