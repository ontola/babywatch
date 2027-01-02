import com.android.build.api.instrumentation.AsmClassVisitorFactory
import com.android.build.api.instrumentation.ClassContext
import com.android.build.api.instrumentation.ClassData
import com.android.build.api.instrumentation.FramesComputationMode
import com.android.build.api.instrumentation.InstrumentationParameters
import com.android.build.api.instrumentation.InstrumentationScope
import org.gradle.api.tasks.Exec
import org.objectweb.asm.ClassVisitor
import org.objectweb.asm.Label
import org.objectweb.asm.MethodVisitor
import org.objectweb.asm.Opcodes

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

// Host-build van dezelfde crate; de API is platformonafhankelijk. Werkt op
// Linux, macOS en Windows: geen shell, en de bibliotheeknaam per OS.
val buildRustHost by tasks.registering(Exec::class) {
    workingDir = coreDir
    commandLine("cargo", "build", "--lib", "--features", "ffi")
}

val generateBindings by tasks.registering(Exec::class) {
    dependsOn(buildRustHost)
    workingDir = coreDir
    val hostLib = System.mapLibraryName("babywatch_core").let {
        // Windows: babywatch_core.dll, elders libbabywatch_core.so/.dylib.
        "target/debug/$it"
    }
    commandLine(
        "cargo", "run", "--features", "ffi,uniffi/cli", "--bin", "uniffi-bindgen", "--",
        "generate", "--library", hostLib, "--language", "kotlin", "--no-format",
        "--out-dir", bindingsOut.get().asFile.absolutePath.replace('\\', '/'),
    )
}

apply(from = rootProject.file("release.gradle.kts"))
val bwVersionName: String by extra
val bwBuildNumber: Int by extra
val bwKeyProps: java.util.Properties by extra

android {
    namespace = "nl.ontola.babywatch.wear"
    compileSdk = 36

    defaultConfig {
        // Zelfde applicationId als de telefoon-app: nodig voor de Wear Data Layer.
        applicationId = "nl.ontola.babywatch"
        minSdk = 30
        targetSdk = 36
        versionCode = 2000000 + bwBuildNumber
        versionName = bwVersionName
        manifestPlaceholders["appLabel"] = "@string/app_name"
        manifestPlaceholders["watchfacePackage"] = "nl.ontola.babywatch.watchface"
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
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
        }
        debug {
            // Ontwikkelen tegen de Galaxy Watch (32-bit): de helft kleiner,
            // dus sneller installeren over wifi.
            ndk { abiFilters += "armeabi-v7a" }
        }
        // Zelfde regel als de telefoon-app: alleen met de uploadsleutel heet
        // dit nl.ontola.babywatch, anders nl.ontola.babywatch.debug met
        // "(debug)" in de naam. Telefoon en horloge krijgen zo samen hetzelfde
        // ID, dus de Data Layer koppelt een debug-telefoon aan een debug-horloge.
        // echtId=true: zie app/android/app/build.gradle.kts.
        val echtId = providers.gradleProperty("echtId").orNull == "true"
        matching { !echtId && (it.name == "debug" || (it.name == "release" && bwKeyProps.isEmpty())) }
            .configureEach {
                applicationIdSuffix = ".debug"
                manifestPlaceholders["appLabel"] = "Babywatch (debug)"
                manifestPlaceholders["watchfacePackage"] = "nl.ontola.babywatch.watchface.debug"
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

// Zelfde aanpassing als in app/android/app/build.gradle.kts: een RTSP-bericht
// dat media3 niet kan lezen overslaan, in plaats van de app te laten crashen.
abstract class SkipBadRtspMessage : AsmClassVisitorFactory<InstrumentationParameters.None> {
    override fun isInstrumentable(classData: ClassData) =
        classData.className == "androidx.media3.exoplayer.rtsp.RtspClient\$MessageListener"

    override fun createClassVisitor(classContext: ClassContext, nextClassVisitor: ClassVisitor): ClassVisitor =
        object : ClassVisitor(Opcodes.ASM9, nextClassVisitor) {
            private var found = false

            override fun visitMethod(
                access: Int, name: String, descriptor: String, signature: String?, exceptions: Array<out String>?,
            ): MethodVisitor {
                val next = super.visitMethod(access, name, descriptor, signature, exceptions)
                if (name != "handleRtspMessage") return next
                found = true
                // try { ... } catch (RuntimeException e) { Log.w("BabywatchRtsp", e) }
                return object : MethodVisitor(Opcodes.ASM9, next) {
                    private val start = Label()
                    private val end = Label()
                    private val handler = Label()

                    override fun visitCode() {
                        super.visitCode()
                        visitTryCatchBlock(start, end, handler, "java/lang/RuntimeException")
                        visitLabel(start)
                    }

                    override fun visitMaxs(maxStack: Int, maxLocals: Int) {
                        visitLabel(end)
                        visitLabel(handler)
                        visitLdcInsn("BabywatchRtsp")
                        visitInsn(Opcodes.SWAP)
                        visitMethodInsn(
                            Opcodes.INVOKESTATIC, "android/util/Log", "w",
                            "(Ljava/lang/String;Ljava/lang/Throwable;)I", false,
                        )
                        visitInsn(Opcodes.POP)
                        visitInsn(Opcodes.RETURN)
                        super.visitMaxs(maxStack, maxLocals)
                    }
                }
            }

            // Heet de methode anders na een update van media3, dan stopt de build.
            override fun visitEnd() {
                check(found) { "media3: RtspClient.MessageListener.handleRtspMessage bestaat niet meer" }
                super.visitEnd()
            }
        }
}

// De lichte stream van de Reolink heeft geen fmtp-regel, en dan weigert media3
// beeld en geluid. Zet op twee plekken in media3 een aanroep naar MissingFmtp:
// waar de regel gelezen wordt, en waar de H.264-video binnenkomt.
abstract class FillMissingFmtp : AsmClassVisitorFactory<InstrumentationParameters.None> {
    override fun isInstrumentable(classData: ClassData) =
        classData.className == "androidx.media3.exoplayer.rtsp.RtspMediaTrack" ||
            classData.className == "androidx.media3.exoplayer.rtsp.reader.RtpH264Reader"

    override fun createClassVisitor(classContext: ClassContext, nextClassVisitor: ClassVisitor): ClassVisitor =
        object : ClassVisitor(Opcodes.ASM9, nextClassVisitor) {
            private val helper = "androidx/media3/exoplayer/rtsp/MissingFmtp"
            private var found = false

            override fun visitMethod(
                access: Int, name: String, descriptor: String, signature: String?, exceptions: Array<out String>?,
            ): MethodVisitor = object : MethodVisitor(
                Opcodes.ASM9, super.visitMethod(access, name, descriptor, signature, exceptions),
            ) {
                override fun visitMethodInsn(
                    opcode: Int, owner: String, method: String, desc: String, isInterface: Boolean,
                ) {
                    val replacement = when {
                        method == "getFmtpParametersAsMap" -> "parameters"
                        method == "track" && owner.endsWith("/ExtractorOutput") -> "track"
                        else -> return super.visitMethodInsn(opcode, owner, method, desc, isInterface)
                    }
                    found = true
                    // Zelfde aanroep, met het object zelf als eerste argument.
                    super.visitMethodInsn(
                        Opcodes.INVOKESTATIC, helper, replacement, "(L$owner;" + desc.drop(1), false,
                    )
                }
            }

            // Heet de methode anders na een update van media3, dan stopt de build.
            override fun visitEnd() {
                check(found) { "media3: geen plek voor MissingFmtp in ${classContext.currentClassData.className}" }
                super.visitEnd()
            }
        }
}

androidComponents {
    onVariants { variant ->
        variant.instrumentation.transformClassesWith(SkipBadRtspMessage::class.java, InstrumentationScope.ALL) {}
        variant.instrumentation.transformClassesWith(FillMissingFmtp::class.java, InstrumentationScope.ALL) {}
        variant.instrumentation.setAsmFramesComputationMode(
            FramesComputationMode.COMPUTE_FRAMES_FOR_INSTRUMENTED_METHODS,
        )
    }
}

dependencies {
    implementation("net.java.dev.jna:jna:5.17.0@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("androidx.wear.watchface:watchface-complications-data-source-ktx:1.2.1")
    implementation("androidx.wear:wear:1.3.0")
    // Icoontje op de wijzerplaat zolang je meeluistert.
    implementation("androidx.wear:wear-ongoing:1.0.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("com.google.android.gms:play-services-wearable:19.0.0")
    implementation("androidx.security:security-crypto:1.1.0")
    // Tegel (opzij vegen vanaf elke wijzerplaat).
    implementation("androidx.wear.tiles:tiles:1.5.0")
    implementation("androidx.wear.protolayout:protolayout:1.3.0")
    implementation("androidx.concurrent:concurrent-futures-ktx:1.2.0")
    // Telefoon-app openen vanaf het horloge.
    implementation("androidx.wear:wear-remote-interactions:1.1.0")
    // Live beeld en geluid van de babycamera (HLS van Home Assistant).
    implementation("androidx.media3:media3-exoplayer:1.11.0")
    implementation("androidx.media3:media3-exoplayer-hls:1.11.0")
    // Live beeld rechtstreeks van de Reolink.
    implementation("androidx.media3:media3-exoplayer-rtsp:1.11.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
