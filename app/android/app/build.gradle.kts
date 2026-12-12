import java.util.Properties

// Release signing: create android/key.properties (see README).
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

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
        val missing = mutableListOf<String>()
        if (!keyProps.containsKey("storeFile")) missing += "android/key.properties (release signing key)"
        if (project.findProperty("ADMOB_APP_ID") == null) missing += "ADMOB_APP_ID in android/gradle.properties"
        if (missing.isNotEmpty()) {
            throw GradleException(
                "Release build is missing: " + missing.joinToString("; ") +
                    ". See README section 5, or pass -PALLOW_DEBUG_RELEASE=true for a local test build."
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
        manifestPlaceholders["admobAppId"] =
            (project.findProperty("ADMOB_APP_ID") as String?) ?: "ca-app-pub-3940256099942544~3347511713"
    }

    signingConfigs {
        if (keyProps.containsKey("storeFile")) {
            create("release") {
                storeFile = file(keyProps["storeFile"] as String)
                storePassword = keyProps["storePassword"] as String
                keyAlias = keyProps["keyAlias"] as String
                keyPassword = keyProps["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keyProps.containsKey("storeFile")) {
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
