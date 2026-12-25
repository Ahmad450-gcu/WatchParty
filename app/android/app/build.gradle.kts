import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.Properties
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key stays outside the project. Without it, release builds are
// signed with the debug key and cannot update an installed app.
val releaseKey = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "com.watchpartyapp.watchparty"
    // Firefox's engine asks for this version.
    compileSdk {
        version = release(37) { minorApiLevel = 0 }
    }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.watchpartyapp.watchparty"
        // -PidSuffix=.trial installs a second copy next to the real app.
        applicationIdSuffix = project.findProperty("idSuffix") as String?
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Firefox's engine, which plays the streaming services, needs Android 8.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The address in invite links: -PinviteHost=party.example.com
        manifestPlaceholders["inviteHost"] =
            (project.findProperty("inviteHost") as String?) ?: "localhost"
    }

    signingConfigs {
        if (releaseKey.containsKey("storeFile")) {
            create("release") {
                storeFile = file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    // Compresses the browser engine, which makes the download much smaller.
    packaging { jniLibs { useLegacyPackaging = true } }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Firefox's engine and the voice library both contain org.webrtc. Only the
// voice library's copy is kept: calls are switched off in the engine.
val geckoView = "org.mozilla.geckoview:geckoview:162.0.20261218144139"
val geckoOriginal: Configuration by configurations.creating { isTransitive = false }

abstract class LeaveOutCalls : DefaultTask() {
    @get:InputFiles
    abstract val original: ConfigurableFileCollection

    @get:OutputFile
    abstract val result: RegularFileProperty

    @TaskAction
    fun run() {
        ZipFile(original.singleFile).use { aar ->
            ZipOutputStream(result.get().asFile.outputStream().buffered()).use { out ->
                for (entry in aar.entries()) {
                    out.putNextEntry(ZipEntry(entry.name))
                    aar.getInputStream(entry).use {
                        if (entry.name == "classes.jar") copyClasses(it, out) else it.copyTo(out)
                    }
                    out.closeEntry()
                }
            }
        }
    }

    private fun copyClasses(jar: InputStream, out: OutputStream) {
        val kept = ByteArrayOutputStream()
        ZipOutputStream(kept).use { to ->
            ZipInputStream(jar).use { from ->
                while (true) {
                    val entry = from.nextEntry ?: break
                    if (entry.name.startsWith("org/webrtc/")) continue
                    to.putNextEntry(ZipEntry(entry.name))
                    from.copyTo(to)
                    to.closeEntry()
                }
            }
        }
        kept.writeTo(out)
    }
}

val geckoWithoutCalls = tasks.register<LeaveOutCalls>("geckoWithoutCalls") {
    original.from(geckoOriginal)
    result.set(layout.buildDirectory.file("gecko/geckoview.aar"))
}

dependencies {
    geckoOriginal("$geckoView@aar")
    implementation(files(geckoWithoutCalls.flatMap { it.result }))
    // What the engine itself needs.
    implementation("$geckoView@pom") { isTransitive = true }
}

flutter {
    source = "../.."
}
