pluginManagement {
    val flutterSdkPath = run {
        val localProps = file("local.properties")
        val fromProps = if (localProps.exists()) {
            val properties = java.util.Properties()
            localProps.inputStream().use { properties.load(it) }
            properties.getProperty("flutter.sdk")
        } else {
            null
        }
        val flutterSdkPath = fromProps ?: System.getenv("FLUTTER_ROOT")
        require(flutterSdkPath != null) { "flutter.sdk not set in local.properties or FLUTTER_ROOT" }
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
    id("org.jetbrains.kotlin.android") version "2.1.20" apply false
}

include(":app")
