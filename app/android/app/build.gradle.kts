plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.zhique.grader"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.zhique.grader"
        // Android 8.0 (API 26) 及以上
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (project.hasProperty("ZHIQUE_KEYSTORE")) {
                storeFile = file(project.property("ZHIQUE_KEYSTORE") as String)
                storePassword = project.property("ZHIQUE_STORE_PASSWORD") as String
                keyAlias = project.property("ZHIQUE_KEY_ALIAS") as String
                keyPassword = project.property("ZHIQUE_KEY_PASSWORD") as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (project.hasProperty("ZHIQUE_KEYSTORE")) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
                }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
