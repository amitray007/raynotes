plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.amitray007.raynotes"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Release signing comes from the environment (see .github/workflows/release.yml).
    // Without RAYNOTES_KEYSTORE, release builds use the debug key.
    val keystore = System.getenv("RAYNOTES_KEYSTORE")
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("RAYNOTES_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("RAYNOTES_KEY_ALIAS")
                keyPassword = System.getenv("RAYNOTES_KEYSTORE_PASSWORD")
            }
        }
    }

    defaultConfig {
        applicationId = "com.amitray007.raynotes"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Raynotes"
    }

    buildTypes {
        // Debug and profile builds install beside the release app as "Raynotes Dev",
        // so a live device session never replaces the signed app or its notes.
        debug {
            applicationIdSuffix = ".dev"
            manifestPlaceholders["appLabel"] = "Raynotes Dev"
        }
        getByName("profile") {
            applicationIdSuffix = ".dev"
            manifestPlaceholders["appLabel"] = "Raynotes Dev"
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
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
