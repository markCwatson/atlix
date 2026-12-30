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
// Debug builds always include Android Auto (manifest entries, car code and
// the Mapbox Android Auto extension) for Desktop Head Unit testing. Release
// builds include none of it unless the define is set, so store uploads don't
// carry the car library or trigger Play's car app review until we're ready.
val dartDefines: Map<String, String> = (project.findProperty("dart-defines") as String?)
    ?.split(",")
    ?.mapNotNull { runCatching { String(Base64.getDecoder().decode(it)) }.getOrNull() }
    ?.mapNotNull { kv -> kv.indexOf('=').takeIf { it > 0 }?.let { kv.substring(0, it) to kv.substring(it + 1) } }
    ?.toMap() ?: emptyMap()
val carEnabled: Boolean = dartDefines["CARPLAY_ENABLED"] == "true"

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
        // Mapbox public token for the Android Auto map (read natively, never
        // stored with the car snapshot). Same MAPBOX_PUBLIC_TOKEN as Dart.
        resValue("string", "atlix_car_mapbox_token", dartDefines["MAPBOX_PUBLIC_TOKEN"] ?: "")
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
        // Car code lives in src/car/kotlin (CarBridge.kt stays in main: it
        // only uses Flutter and org.json, and MainActivity always attaches it).
        getByName("debug").java.srcDir("src/car/kotlin")
        if (carEnabled) {
            getByName("release").manifest.srcFile("src/car/AndroidManifest.xml")
            getByName("release").java.srcDir("src/car/kotlin")
        }
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            isReturnDefaultValues = true
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Mapbox Android Auto extension (ndk27 build, same version as the Maps
    // SDK that mapbox_maps_flutter 2.20.0 uses). Brings androidx.car.app.
    // Debug always; release only with CARPLAY_ENABLED (see top of file).
    val carExtension = "com.mapbox.extension:maps-androidauto-ndk27:11.20.0"
    add("debugImplementation", carExtension)
    if (carEnabled) add("releaseImplementation", carExtension)

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    testImplementation("androidx.car.app:app-testing:1.4.0")
    testImplementation("org.robolectric:robolectric:4.13")
    testImplementation("androidx.test:core:1.6.1")
}
