plugins {
    id("com.android.application")
}

// Watch Face Format: geen code, alleen resources. Google Play eist dat
// watchfaces een eigen pakket zijn.
android {
    namespace = "nl.ontola.babywatch.watchface"
    compileSdk = 36

    defaultConfig {
        applicationId = "nl.ontola.babywatch.watchface"
        minSdk = 33
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
}
