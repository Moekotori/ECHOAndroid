import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val androidLocalProperties = Properties().apply {
    rootProject.file("local.properties").takeIf { it.isFile }?.inputStream()?.use { load(it) }
}

android {
    namespace = "app.echo.echo_mobile"
    compileSdk = 37
    // Match the toolchain used by ECHOAndroid's playback and USB modules.
    ndkVersion = "27.2.12479018"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.echo.android"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["echoOneDriveClientId"] = providers.gradleProperty("ECHO_ONEDRIVE_CLIENT_ID")
            .orElse(providers.environmentVariable("ECHO_ONEDRIVE_CLIENT_ID"))
            .getOrElse(androidLocalProperties.getProperty("ECHO_ONEDRIVE_CLIENT_ID", ""))
    }

    // Compress native libraries in APKs. Android extracts them on install.
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    buildTypes.configureEach {
        if (name == "debug" || name == "profile") {
            applicationIdSuffix = ".dev"
        }
    }

    val signingPath = providers.environmentVariable("ECHO_ANDROID_SIGNING_PROPERTIES").orNull
        ?: androidLocalProperties.getProperty("echo.signingProperties")
    val keyProperties = rootProject.file(signingPath ?: "key.properties")
    if (signingPath != null) {
        require(keyProperties.isFile) { "Android release signing properties file not found" }
    }
    if (keyProperties.isFile) {
        val keys = Properties().apply { keyProperties.inputStream().use { load(it) } }
        val releaseKey = signingConfigs.maybeCreate("release").apply {
            storeFile = keyProperties.parentFile.resolve(keys.getProperty("storeFile"))
            storePassword = keys.getProperty("storePassword")
            keyAlias = keys.getProperty("keyAlias")
            keyPassword = keys.getProperty("keyPassword")
        }
        buildTypes.getByName("release").signingConfig = releaseKey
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
