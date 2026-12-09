import java.net.URI
import java.util.Base64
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

// Flutter passes the same compile-time defines to Dart and Gradle. A custom
// provider therefore always gets a separate application sandbox.
val devProvider = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",").filter { it.isNotEmpty() }
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    .filter { it.startsWith("BABYWATCH_DEV_ACCOUNT_PROVIDER=") }
    .map { it.substringAfter('=') }
val devBuild = devProvider.isNotEmpty()
if (devBuild) {
    val origin = URI(devProvider.single())
    require(origin.scheme == "https" && !origin.host.isNullOrBlank() &&
        origin.host.lowercase() !in setOf("atomic.place", "app.atomic.place") &&
        origin.rawUserInfo == null && origin.rawPath in setOf("", "/") &&
        origin.rawQuery == null && origin.rawFragment == null) {
        "BABYWATCH_DEV_ACCOUNT_PROVIDER must be a test HTTPS origin"
    }
}

androidComponents.beforeVariants { variant ->
    if (devBuild && variant.buildType != "debug") variant.enable = false
}

android {
    buildFeatures.resValues = true
    namespace = "nl.ontola.babywatch"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (devBuild) "nl.ontola.babywatch.vaultdev" else "nl.ontola.babywatch"
        resValue("string", "babywatch_application_id", applicationId!!)
        manifestPlaceholders["babywatchLabel"] = if (devBuild) "Babywatch Vault Dev" else "Babywatch"
        manifestPlaceholders["babywatchScheme"] = if (devBuild) "babywatchdev" else "babywatch"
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
                ?: signingConfigs.getByName("debug")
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
}
