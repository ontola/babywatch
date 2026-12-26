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
        manifestPlaceholders["appLabel"] = "Babywatch"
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

    // Alleen een build met de uploadsleutel heet nl.ontola.babywatch. Elke
    // andere build (debug, profile en release zonder key.properties) krijgt
    // .debug en "(debug)" in de naam, zodat hij naast de Play-versie staat.
    // Onder hetzelfde ID weigert Android een app met een andere sleutel, en
    // kan Play de winkelversie daarna niet meer bijwerken. De horloge-app
    // (wear/) volgt dezelfde regel, zodat de Wear Data Layer blijft koppelen.
    // Met de Gradle-property echtId=true houdt een lokale build het echte ID,
    // om een app bij te werken die al met deze debugsleutel is geïnstalleerd.
    val echtId = providers.gradleProperty("echtId").orNull == "true"
    val lokaleBuilds = if (echtId) emptySet() else buildSet {
        add("debug")
        add("profile")
        if (keyProps.isEmpty()) add("release")
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
        }
        matching { it.name in lokaleBuilds }.configureEach {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["appLabel"] = "Babywatch (debug)"
        }
    }
    // Snelkoppelingen noemen hun package letterlijk; src/lokaal heeft die met .debug.
    sourceSets.matching { it.name in lokaleBuilds }.configureEach {
        res.srcDir("src/lokaal/res")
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
