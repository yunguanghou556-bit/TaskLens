import java.io.File
import java.security.KeyStore
import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePath: String? = System.getenv("ANDROID_KEYSTORE_PATH")
val keystorePassword: String? = System.getenv("ANDROID_KEYSTORE_PASSWORD")
val keyAliasEnv: String? = System.getenv("ANDROID_KEY_ALIAS")
val keyPasswordEnv: String? = System.getenv("ANDROID_KEY_PASSWORD")
val hasReleaseSigning = !keystorePath.isNullOrBlank() &&
    !keystorePassword.isNullOrBlank() &&
    !keyAliasEnv.isNullOrBlank() &&
    !keyPasswordEnv.isNullOrBlank()

// Keep unsigned local builds separate. Never deliver a release with a different key.
if (hasReleaseSigning) {
    val store = KeyStore.getInstance("JKS")
    File(requireNotNull(keystorePath)).inputStream().use {
        store.load(it, requireNotNull(keystorePassword).toCharArray())
    }
    val cert = requireNotNull(store.getCertificate(keyAliasEnv))
    val fingerprint = MessageDigest.getInstance("SHA-256").digest(cert.encoded)
        .joinToString("") { "%02X".format(it) }
    check(fingerprint == "B5348D2C1DAC277797C826E617D546AAF21F740C4FDF0335F4CF3B63DEE8AA53") {
        "TaskLens signing certificate mismatch"
    }
}

android {
    namespace = "com.tasklens.app"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt") }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // Test and official builds share an update identity, separate from legacy debug installs.
        applicationId = "com.tasklens.mobile"
        manifestPlaceholders["taskLensLabel"] = if (flutter.versionName.startsWith("0.")) "TaskLens 测试版" else "TaskLens"
        minSdk = 23
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = if (flutter.versionName.endsWith(".0")) flutter.versionName.removeSuffix(".0") else flutter.versionName
        multiDexEnabled = true
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = File(keystorePath!!)
                storePassword = keystorePassword
                keyAlias = keyAliasEnv
                keyPassword = keyPasswordEnv
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            if (!hasReleaseSigning) applicationIdSuffix = ".unsignedtest"
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
}
