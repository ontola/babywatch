plugins {
    id("com.android.application")
}

// Watch Face Format: geen code, alleen resources. Google Play eist dat
// watchfaces een eigen pakket zijn.
apply(from = rootProject.file("release.gradle.kts"))
val bwVersionName: String by extra
val bwBuildNumber: Int by extra
val bwKeyProps: java.util.Properties by extra

// De lokale wijzerplaat haalt zijn knoppen uit de lokale horloge-app
// (nl.ontola.babywatch.debug). Watch Face Format kent geen placeholders, dus
// lokale builds krijgen een gegenereerde kopie die voorgaat op die in main.
val lokaleWijzerplaat = layout.buildDirectory.dir("generated/lokaleWijzerplaat")
val maakLokaleWijzerplaat by tasks.registering {
    val bron = file("src/main/res/raw/watchface.xml")
    val doel = lokaleWijzerplaat
    inputs.file(bron)
    outputs.dir(doel)
    doLast {
        val uit = doel.get().file("raw/watchface.xml").asFile
        uit.parentFile.mkdirs()
        uit.writeText(bron.readText().replace("\"nl.ontola.babywatch/", "\"nl.ontola.babywatch.debug/"))
    }
}

android {
    namespace = "nl.ontola.babywatch.watchface"
    compileSdk = 36

    defaultConfig {
        applicationId = "nl.ontola.babywatch.watchface"
        minSdk = 34 // Watch Face Format 2 vraagt Wear OS 5 (API 34)
        targetSdk = 36
        versionCode = bwBuildNumber
        versionName = bwVersionName
        manifestPlaceholders["appLabel"] = "@string/app_name"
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

    // Zelfde regel als de telefoon- en horloge-app: zonder uploadsleutel een
    // eigen ID en "(debug)" in de naam. echtId=true: zie
    // app/android/app/build.gradle.kts.
    val echtId = providers.gradleProperty("echtId").orNull == "true"
    val lokaleBuilds = if (echtId) emptySet() else buildSet {
        add("debug")
        if (bwKeyProps.isEmpty()) add("release")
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
        matching { it.name in lokaleBuilds }.configureEach {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["appLabel"] = "Babywatch (debug)"
        }
    }
    sourceSets.matching { it.name in lokaleBuilds }.configureEach {
        res.srcDir(lokaleWijzerplaat)
    }
}

tasks.named("preBuild") { dependsOn(maakLokaleWijzerplaat) }
