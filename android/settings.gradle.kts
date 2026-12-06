pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    // The Kotlin Gradle Plugin is not declared here on purpose. Since AGP 9
    // the Kotlin support is built into AGP itself, so applying
    // `org.jetbrains.kotlin.android` is deprecated and prints
    //
    //   w: Deprecated 'org.jetbrains.kotlin.android' plugin usage
    //
    // for the app and for every Flutter plugin sub-project.
    //
    // https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers
    // Generates the Android OAuth resources (including
    // `default_web_client_id`) required by Firebase Auth's Google provider
    // flow from `android/app/google-services.json`.
    id("com.google.gms.google-services") version "4.4.4" apply false
}

include(":app")
