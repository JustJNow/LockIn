plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.joppebergmans.buzzee"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.joppebergmans.buzzee"
        // 26, not Flutter's default 24. The blocker needs
        // WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY (API 26) for the
        // block screen, and java.time in QuotaEngine (also API 26 without
        // desugaring). Costs Android 7.x support, which is irrelevant for a
        // sideloaded single-user app.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // QuotaEngine is deliberately free of Android imports so the blocker's only
    // real arithmetic can be tested on the JVM with `./gradlew test`, rather
    // than needing a device.
    testImplementation("junit:junit:4.13.2")
}
