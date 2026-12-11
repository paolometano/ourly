/*
 * Android app module build script.
 * Release signing is read from android/key.properties (never committed).
 * See docs/DEPLOYMENT.md, section "Create a release signing key".
 */
import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}
// Load release signing credentials when the developer has created key.properties.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.example.our_app"
    compileSdk = maxOf(36, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Keep this ID: changing it breaks in-place upgrades and the on-device
        // chat private key. See docs/DEPLOYMENT.md before changing it.
        applicationId = "com.example.our_app"
        minSdk = maxOf(23, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        // Version code/name come from pubspec.yaml (or --build-number/--build-name).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // SharedPreferences' JNI bridge looks up Kotlin types by name.
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Use the production key when key.properties exists. Otherwise fall back
            // to the debug key so local `flutter run --release` still works; such a
            // build must NOT be published (the build prints a warning below).
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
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

if (!hasReleaseKey) {
    logger.warn("WARNING: android/key.properties not found - release builds use the DEBUG key. Do not publish them.")
}


dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation(platform("com.google.firebase:firebase-bom:35.0.0"))
    implementation("com.google.firebase:firebase-auth")
    implementation("com.google.firebase:firebase-firestore")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("com.google.android.gms:play-services-location:21.3.0")
}

// Flutter encodes --dart-define values into the Gradle `dart-defines`
// property. Fail release builds early instead of producing an APK whose map
// can never initialize. The public Mapbox token is never written to source.
gradle.taskGraph.whenReady {
    val buildingRelease = allTasks.any {
        it.project == project && it.name.contains("release", ignoreCase = true)
    }
    if (buildingRelease) {
        val definitions = (project.findProperty("dart-defines") as String?)
            ?.split(',')
            ?.mapNotNull { encoded ->
                runCatching { String(Base64.getDecoder().decode(encoded)) }.getOrNull()
            }
            .orEmpty()
        val mapboxToken = definitions
            .firstOrNull { it.startsWith("MAPBOX_ACCESS_TOKEN=") }
            ?.substringAfter('=')
            ?.trim()
        if (mapboxToken.isNullOrEmpty()) {
            throw GradleException(
                "Release build blocked: pass a public Mapbox token with " +
                    "--dart-define=MAPBOX_ACCESS_TOKEN=<token>."
            )
        }
    }
}
