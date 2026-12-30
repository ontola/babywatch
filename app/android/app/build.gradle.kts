import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release-signing: de uploadsleutel staat buiten git, in key.properties in de
// root van de repo (zie docs/release.md). Zonder dat bestand tekent release
// met de debugsleutel, zodat lokaal installeren blijft werken.
val keyProps = Properties().apply {
    val f = rootProject.file("../../key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "nl.ontola.babywatch"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "nl.ontola.babywatch"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Versie uit app/pubspec.yaml. De horloge-app deelt dit package en telt
        // 2.000.000 op bij hetzelfde buildnummer (wear/version.gradle.kts).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProps.isNotEmpty()) {
            create("upload") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
                ?: if (System.getenv("BW_REQUIRE_UPLOAD_KEY") == "1") {
                    throw GradleException("Geen key.properties: een winkelbuild tekent nooit met de debugsleutel.")
                } else {
                    signingConfigs.getByName("debug")
                }
        }
        // Lokale builds hebben een andere handtekening dan de Play-versie en
        // krijgen daarom een eigen identiteit: ze staan ernaast in plaats van
        // eroverheen. Naam "(debug)" komt uit src/debug en src/profile.
        configureEach {
            if (name != "release") applicationIdSuffix = ".debug"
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
    // Wear Data Layer: stuurt de koppeling naar het horloge.
    implementation("com.google.android.gms:play-services-wearable:19.0.0")
    // Websocket naar Home Assistant voor de camerasensoren.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // Camerageluid op de achtergrond zonder beeld (CameraAudio in Monitor.kt).
    // Zelfde versie als video_player_android.
    implementation("androidx.media3:media3-exoplayer:1.9.2")
    implementation("androidx.media3:media3-exoplayer-hls:1.9.2")
    implementation("androidx.media3:media3-exoplayer-rtsp:1.9.2")
}
