import java.util.Properties

// Release signing: android/key.properties (git-ignored), four keys:
//   storeFile=/Users/<you>/kahani-keys/kahani-upload.jks
//   storePassword=...
//   keyAlias=upload
//   keyPassword=...
// storeFile is an absolute path (recommended: keep the .jks OUTSIDE the repo),
// a "~/" path, or a path relative to android/ (the folder holding
// key.properties), NOT android/app. See docs/SUBMIT_TODAY.md step 10.
val keyPropsFile: File = rootProject.file("key.properties")
val keyProps = Properties().apply {
    if (keyPropsFile.exists()) keyPropsFile.inputStream().use { load(it) }
}
val signingKeyNames = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val missingSigningKeys = signingKeyNames.filter { keyProps.getProperty(it).isNullOrBlank() }
val releaseStoreFile: File? = keyProps.getProperty("storeFile")?.trim()?.takeIf { it.isNotEmpty() }?.let {
    if (it.startsWith("~/")) File(System.getProperty("user.home"), it.substring(2)) else rootProject.file(it)
}
val hasReleaseSigning = keyPropsFile.exists() && missingSigningKeys.isEmpty() && releaseStoreFile?.isFile == true

// AdMob APP id (with "~", not an ad unit id) from android/gradle.properties or -PADMOB_APP_ID.
val testAdmobAppId = "ca-app-pub-3940256099942544~3347511713"
val admobAppId: String? = (project.findProperty("ADMOB_APP_ID") as String?)?.trim()?.takeIf { it.isNotEmpty() }

// Store builds must have a real signing key and AdMob app id. For a local
// test build without them pass -PALLOW_DEBUG_RELEASE=true (or put
// ALLOW_DEBUG_RELEASE=true in android/gradle.properties): it then signs with
// the debug key and uses Google's TEST AdMob app id.
val allowDebugRelease = (project.findProperty("ALLOW_DEBUG_RELEASE") as String?)?.toBoolean() == true
gradle.taskGraph.whenReady {
    val releasing = allTasks.any { t ->
        t.project == project && t.name.contains("Release") &&
            (t.name.startsWith("assemble") || t.name.startsWith("bundle"))
    }
    if (releasing && !allowDebugRelease) {
        val problems = mutableListOf<String>()
        if (!keyPropsFile.exists()) {
            problems += "android/key.properties not found (expected at ${keyPropsFile.path}). " +
                "Create it with storeFile, storePassword, keyAlias and keyPassword."
        } else {
            if (missingSigningKeys.isNotEmpty()) {
                problems += "android/key.properties is missing or has empty: " + missingSigningKeys.joinToString(", ")
            }
            if (releaseStoreFile != null && !releaseStoreFile.isFile) {
                problems += "storeFile does not exist: ${releaseStoreFile.path} " +
                    "(use an absolute path; a relative path is resolved from android/, not android/app)"
            }
        }
        when {
            admobAppId == null ->
                problems += "ADMOB_APP_ID missing: add ADMOB_APP_ID=ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY " +
                    "to android/gradle.properties (AdMob > Apps > Kahani (Android) > App settings > App ID)"
            admobAppId.startsWith("ca-app-pub-3940256099942544") ->
                problems += "ADMOB_APP_ID is Google's TEST app id; use Kahani's real Android AdMob app id"
            !admobAppId.contains("~") ->
                problems += "ADMOB_APP_ID=$admobAppId looks like an ad UNIT id; the APP id contains \"~\""
        }
        if (problems.isNotEmpty()) {
            throw GradleException(
                "Release build refused:\n  - " + problems.joinToString("\n  - ") +
                    "\nSee docs/SUBMIT_TODAY.md step 10, or pass -PALLOW_DEBUG_RELEASE=true for a local test build."
            )
        }
    }
}

plugins {
    id("com.android.application")
    // gradle.properties has android.builtInKotlin=false, so the Kotlin plugin
    // must be applied explicitly (MainActivity.kt + the kotlin {} block below need it).
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase Crashlytics (lib/services/crash_reporting.dart) only once the owner
// has put google-services.json here (docs/LAUNCH_CHECKLIST.md). Without the
// file the app builds as before and crash reporting stays off.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
    apply(plugin = "com.google.firebase.crashlytics")
}

android {
    namespace = "com.kahani.kahani"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // Release builds run "lint vital". AGP 9's lint needs Java 21 (it calls
    // List.removeLast()); on JDK 17 it crashes inside plugin modules
    // (e.g. :firebase_core:lintVitalAnalyzeRelease, NoSuchMethodError). So it
    // runs only on JDK 21+. Install JDK 21 (brew install openjdk@21, then
    // flutter config --jdk-dir=...) to get the release lint check back.
    lint {
        checkReleaseBuilds = JavaVersion.current() >= JavaVersion.VERSION_21
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Change this to your final id BEFORE the first Play Store upload; it can never change after.
        applicationId = "com.kahani.kahani"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["admobAppId"] = admobAppId ?: testAdmobAppId
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = releaseStoreFile
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Debug key only for -PALLOW_DEBUG_RELEASE=true test builds (the check above refuses otherwise).
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Play Install Referrer: a new install from a share link opens that part (InstallReferrer.kt).
    implementation("com.android.installreferrer:installreferrer:2.2")
}
