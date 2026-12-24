import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing key, kept out of the repo. CI writes key.properties from
// repository secrets; locally the file is absent and the build falls back to
// the debug key so `flutter run --release` still works. Every release APK is
// signed with the one shared key, so updates install over each other instead
// of forcing an uninstall.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

// One `-Ptarget-platform` (build_apk.sh, the phone deploy) means one device ABI.
// Flutter's plugin packs all three ABIs (armeabi-v7a, arm64-v8a, x86_64), and
// the plugins' prebuilt .so files for each, so every ABI's libs were merged,
// stripped and zipped for nothing: the 67 MB emulator APK carried arm64 libs.
// Keep only the requested ABI. Without the property (CI's all-ABI build)
// Flutter's default list stays as it is.
val singleAbi: String? = providers.gradleProperty("target-platform").orNull
    ?.takeIf { !it.contains(',') }
    ?.let {
        mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )[it]
    }

android {
    namespace = "com.kuhy.dufs_client"
    // Pinned above `flutter.compileSdkVersion` (36 on Flutter 3.47.2):
    // flutter_secure_storage 11.0.0, which arrives with crdt_sync_flutter
    // v0.3.1, publishes AAR metadata demanding API 37 or later. That in
    // turn needs AGP > 9.1.0, which needs Gradle >= 9.5.0 -- see
    // settings.gradle.kts and gradle-wrapper.properties.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.kuhy.dufs_client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Downloads land in the public Download/ collection through
        // MediaStore.Downloads, which only exists from API 29 (Android 10).
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        singleAbi?.let { abi ->
            ndk {
                abiFilters.clear()
                abiFilters.add(abi)
            }
        }
    }

    signingConfigs {
        if (keystoreProperties.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    // lintVital re-analyses every plugin module on each release build (about
    // 28 s of CPU, measured with --profile), which pushed local release builds
    // past the 60 s build-slot budget (scripts/build_apk.sh). CI (CI=true on
    // GitHub's runners) keeps it as the release lint gate.
    lint {
        checkReleaseBuilds = System.getenv("CI") == "true"
    }

    buildTypes {
        release {
            // Falls back to the debug key only when key.properties is absent
            // (a fresh clone or a local run), so `flutter run --release` works.
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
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

// The Dart code compiles beside Kotlin, R8 and packaging: see flutter_worker.gradle.
apply(from = rootProject.file("flutter_worker.gradle"))
