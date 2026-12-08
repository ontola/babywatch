plugins {
    id("com.android.application")
}

// Watch Face Format: geen code, alleen resources. Google Play eist dat
// watchfaces een eigen pakket zijn.
apply(from = rootProject.file("release.gradle.kts"))
val bwVersionName: String by extra
val bwBuildNumber: Int by extra
val bwKeyProps: java.util.Properties by extra

android {
    namespace = "nl.ontola.babywatch.watchface"
    compileSdk = 36

    defaultConfig {
        applicationId = "nl.ontola.babywatch.watchface"
        minSdk = 34 // Watch Face Format 2 vraagt Wear OS 5 (API 34)
        targetSdk = 36
        versionCode = bwBuildNumber
        versionName = bwVersionName
    }

    signingConfigs {
        if (bwKeyProps.isNotEmpty()) {
            create("upload") {
                storeFile = file(bwKeyProps.getProperty("storeFile"))
                storePassword = bwKeyProps.getProperty("storePassword")
                keyAlias = bwKeyProps.getProperty("keyAlias")
                keyPassword = bwKeyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Een watchface (minSdk 33+) mag geen dex hebben; R8 haalt de
            // gegenereerde R-klassen weg, anders weigert bundleRelease.
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
        }
    }
}
