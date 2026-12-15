import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is read from environment variables injected by CI from
// GitHub Secrets. A local `android/key.properties` (never committed) is still
// honoured for development builds. When neither is present the release build
// falls back to debug signing so pull requests and forks can still compile.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val signingValue: (String, String) -> String? = { envName, propertyName ->
    val fromEnv = System.getenv(envName)?.takeIf { it.isNotBlank() }
    fromEnv ?: (keystoreProperties[propertyName] as String?)?.takeIf { it.isNotBlank() }
}

android {
    namespace = "com.redv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.redv"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    signingConfigs {
        val storePath = signingValue("REDV_STORE_FILE", "storeFile")
        val storePasswordValue = signingValue("REDV_STORE_PASSWORD", "storePassword")
        val keyAliasValue = signingValue("REDV_KEY_ALIAS", "keyAlias")
        val keyPasswordValue = signingValue("REDV_KEY_PASSWORD", "keyPassword")

        if (
            storePath != null &&
            storePasswordValue != null &&
            keyAliasValue != null &&
            keyPasswordValue != null &&
            file(storePath).exists() &&
            file(storePath).length() > 0L
        ) {
            create("release") {
                storeFile = file(storePath)
                storePassword = storePasswordValue
                keyAlias = keyAliasValue
                keyPassword = keyPasswordValue
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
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
    // Bundled Python 3 + yt-dlp + QuickJS, used by BrowserPage to probe any
    // page for downloadable video/audio. Maven Central coordinates.
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
}
