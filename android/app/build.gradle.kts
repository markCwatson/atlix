import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload-key signing for Play. android/key.properties is gitignored; when it is
// absent (CI, fresh clones) release builds fall back to the debug key so dev
// builds keep working.
val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keyPropertiesFile.exists()
if (hasReleaseKey) {
    keyPropertiesFile.inputStream().use { keyProperties.load(it) }
}

// CarPlay / Android Auto switch: the same --dart-define=CARPLAY_ENABLED=true
// Flutter passes to Dart arrives here base64-encoded in "dart-defines".
// Debug builds always include the Android Auto manifest entries (for DHU
// testing); release builds only when the define is set, so store uploads
// don't trigger Play's car app review until we're ready.
val carEnabled: Boolean = (project.findProperty("dart-defines") as String?)
    ?.split(",")
    ?.map { String(Base64.getDecoder().decode(it)) }
    ?.any { it == "CARPLAY_ENABLED=true" } ?: false

android {
    namespace = "dev.markcwatson.atlix"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.markcwatson.atlix"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    sourceSets {
        if (carEnabled) {
            getByName("release").manifest.srcFile("src/car/AndroidManifest.xml")
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Mapbox Android Auto extension (same version as the Maps SDK that
    // mapbox_maps_flutter 2.20.0 uses). The plugin ships the ndk27 build of
    // the Maps SDK, so the extension's default Maps SDK is excluded.
    implementation("com.mapbox.extension:maps-androidauto-ndk27:11.20.0")
}
