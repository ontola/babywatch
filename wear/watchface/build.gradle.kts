plugins {
    id("com.android.application")
}

// Watch Face Format: geen code, alleen resources. Google Play eist dat
// watchfaces een eigen pakket zijn.
apply(from = rootProject.file("release.gradle.kts"))
val bwVersionName: String by extra
val bwBuildNumber: Int by extra
val bwKeyProps: java.util.Properties by extra
val bwRequireUploadKey: Boolean by extra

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
        debug {
            // Lokale build naast de Play-versie; knoppen uit de lokale horloge-app.
            applicationIdSuffix = ".debug"
        }
        release {
            // Een watchface (minSdk 33+) mag geen dex hebben; R8 haalt de
            // gegenereerde R-klassen weg, anders weigert bundleRelease.
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.findByName("upload")
                ?: if (bwRequireUploadKey) {
                    throw GradleException("Geen key.properties: een winkelbuild tekent nooit met de debugsleutel.")
                } else {
                    signingConfigs.getByName("debug")
                }
        }
    }
}

// De lokale wijzerplaat haalt zijn complicaties uit de lokale horloge-app
// (nl.ontola.babywatch.debug). WFF-XML kent geen placeholders, dus de debug-
// build krijgt een gegenereerde kopie die de main-versie overschrijft.
val debugFaceDir = layout.buildDirectory.dir("generated/debugFace")
val generateDebugFace by tasks.registering {
    val src = file("src/main/res/raw/watchface.xml")
    inputs.file(src)
    outputs.dir(debugFaceDir)
    doLast {
        val out = debugFaceDir.get().file("raw/watchface.xml").asFile
        out.parentFile.mkdirs()
        out.writeText(src.readText().replace("nl.ontola.babywatch/", "nl.ontola.babywatch.debug/"))
    }
}
android.sourceSets["debug"].res.srcDir(debugFaceDir)
tasks.named("preBuild") { dependsOn(generateDebugFace) }
