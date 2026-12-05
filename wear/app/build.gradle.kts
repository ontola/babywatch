import org.gradle.api.tasks.Exec

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// De Rust-kern staat in ../../core. Deze taken bouwen hem voor het horloge
// (cargo-ndk) en genereren de Kotlin-bindings (UniFFI).
val coreDir = rootProject.projectDir.resolve("../core")
val jniOut = layout.buildDirectory.dir("rustJniLibs")
val bindingsOut = layout.buildDirectory.dir("generated/uniffi")

val buildRustAndroid by tasks.registering(Exec::class) {
    workingDir = coreDir
    commandLine(
        "cargo", "ndk",
        "-t", "arm64-v8a", "-t", "armeabi-v7a",
        "-o", jniOut.get().asFile.absolutePath,
        "build", "--release", "--lib", "--features", "ffi",
    )
}

val generateBindings by tasks.registering(Exec::class) {
    workingDir = coreDir
    // Bindings uit een host-build van dezelfde crate; de API is platformonafhankelijk.
    commandLine(
        "sh", "-c",
        "cargo build --lib --features ffi && " +
            "cargo run --features ffi,uniffi/cli --bin uniffi-bindgen -- generate " +
            "--library target/debug/libbabywatch_core.so --language kotlin --no-format " +
            "--out-dir ${bindingsOut.get().asFile.absolutePath}",
    )
}

android {
    namespace = "nl.ontola.babywatch.wear"
    compileSdk = 36

    defaultConfig {
        // Zelfde applicationId als de telefoon-app: nodig voor de Wear Data Layer.
        applicationId = "nl.ontola.babywatch"
        minSdk = 30
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets["main"].jniLibs.srcDir(jniOut)
    sourceSets["main"].java.srcDir(bindingsOut)
}

kotlin {
    jvmToolchain(17)
}

tasks.named("preBuild") {
    dependsOn(buildRustAndroid, generateBindings)
}

dependencies {
    implementation("net.java.dev.jna:jna:5.17.0@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("androidx.wear.watchface:watchface-complications-data-source-ktx:1.2.1")
    implementation("androidx.wear:wear:1.3.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("com.google.android.gms:play-services-wearable:19.0.0")
    implementation("androidx.security:security-crypto:1.1.0")
}
