import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "dev.storyforge.storyforge_mobile"
    // Google Play requires target API 36 since 2026-08-31.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.storyforge.storyforge_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // flutter_secure_storage 10 requires API 23 (Android 6.0).
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Upload key: android/key.properties (git-ignored) with storeFile, storePassword, keyAlias,
        // keyPassword. CI writes it from secrets. See docs/ENGINEERING.md, "Releasing".
        if (keystoreProps.isNotEmpty()) {
            create("release") {
                storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }
    // Profile builds are debug-signed by default. When the upload key is present they use it, so a
    // profile build installs over a release build as an update (scripts\run-style-accuracy.ps1)
    // instead of Flutter uninstalling the app (and its data) on a signature mismatch. The Flutter
    // plugin adds the "profile" type, so it is matched by name rather than looked up.
    buildTypes.matching { it.name == "profile" }.configureEach {
        if (keystoreProps.isNotEmpty()) signingConfig = signingConfigs.getByName("release")
    }
    sourceSets {
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    testOptions {
        unitTests {
            all {
                it.useJUnitPlatform()
                it.testLogging {
                    events("passed", "skipped", "failed")
                }
            }
        }
    }
    buildTypes {
        release {
            // Local test builds without a key fall back to debug signing; the Play bundle task
            // below refuses to build that way.
            signingConfig = if (keystoreProps.isNotEmpty()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

gradle.taskGraph.whenReady {
    if (allTasks.any { it.name == "bundleRelease" } && keystoreProps.isEmpty()) {
        throw GradleException("bundleRelease needs android/key.properties (an upload key). A debug-signed bundle cannot be published.")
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
    testImplementation("org.junit.jupiter:junit-jupiter:5.10.2")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher:1.10.2")
}
