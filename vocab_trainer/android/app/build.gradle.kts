import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release signing key's details live in android/key.properties, which git
// ignores (see NOTES.md, "Signing"). Only release builds need it.
val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
if (keyPropertiesFile.exists()) {
    keyPropertiesFile.inputStream().use { keyProperties.load(it) }
}

android {
    namespace = "com.will.vocab_trainer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.will.vocab_trainer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The name under the app's icon is appName + labelSuffix (see
        // AndroidManifest.xml): the flavor gives the name, debug builds add
        // " (dev)".
        manifestPlaceholders["labelSuffix"] = ""
    }

    // Two versions of the app from one codebase (see "Commands" in
    // CLAUDE.md). Each has its own app ID and name, so both can be installed
    // at once. Their Android code and permissions are the same (src/main/);
    // only their Dart code differs (the AI app adds Claude).
    flavorDimensions += "features"
    productFlavors {
        create("ai") {
            dimension = "features"
            // Keeps the original app ID, so the existing install (and its
            // decks) became the AI app.
            manifestPlaceholders["appName"] = "Vocab Trainer AI"
        }
        create("plain") {
            dimension = "features"
            applicationIdSuffix = ".plain"
            manifestPlaceholders["appName"] = "Vocab Trainer"
        }
    }

    signingConfigs {
        create("release") {
            if (keyPropertiesFile.exists()) {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
        debug {
            // Development builds (F5 / flutter run) install as a separate app,
            // e.g. "Vocab Trainer AI (dev)", so they never clash with the real
            // app or touch its data. They're signed with this laptop's debug
            // key.
            applicationIdSuffix = ".debug"
            manifestPlaceholders["labelSuffix"] = " (dev)"
        }
    }
}

// A release build without the key would be unsigned (or, worse, signed with
// the wrong key), so stop with a clear message instead. Debug builds don't
// need the key and aren't affected.
gradle.taskGraph.whenReady {
    // e.g. assembleAiRelease, bundlePlainRelease.
    val buildingRelease = allTasks.any { it.name.matches(Regex("(assemble|bundle)\\w*Release")) }
    if (buildingRelease && !keyPropertiesFile.exists()) {
        throw GradleException(
            "Release builds need android/key.properties with the signing key's " +
                "details. See NOTES.md, \"Signing\".",
        )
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
