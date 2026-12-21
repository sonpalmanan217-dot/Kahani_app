# Kahani release R8 rules (app module, release build type only).
#
# R8 (shrink + obfuscate + optimize) is on for every release build:
# build.gradle.kts sets isMinifyEnabled/isShrinkResources explicitly, so it
# stays on even with `flutter build --no-shrink`. Libraries ship their own
# consumer rules (Firebase, Media3/ExoPlayer, androidx.credentials,
# google_sign_in, Play Install Referrer); this file only adds what the app
# needs on top. Check a change with the release APK on a device:
# start-up, Home, open an episode (ExoPlayer), Google sign-in.

# --- Flutter (same as flutter_tools/gradle/flutter_proguard_rules.pro, which
# the Flutter Gradle plugin adds only when shrinking is not turned off) ---
-dontwarn io.flutter.plugin.**
-dontwarn android.**
-if class * implements io.flutter.embedding.engine.plugins.FlutterPlugin
-keep,allowshrinking,allowobfuscation class <1>

# --- Credential Manager (google_sign_in 7 on Android) finds its Play
# services provider by reflection. The library ships this rule; it is
# repeated here so a library update cannot silently break Google sign-in. ---
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** { *; }

# --- Stack traces: keep line numbers for Crashlytics (the Crashlytics Gradle
# plugin uploads mapping.txt), but do not ship real source file names. ---
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# --- Release logging: drop verbose/debug/info logcat calls from all Java and
# Kotlin code (the app, plugins, Firebase), and every Media3/ExoPlayer log
# line (errors there can name hosts or data specs). Warnings and errors from
# android.util.Log stay. Debug builds are not affected (no R8). ---
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
-assumenosideeffects class androidx.media3.common.util.Log {
    public static void d(...);
    public static void i(...);
    public static void w(...);
    public static void e(...);
}
