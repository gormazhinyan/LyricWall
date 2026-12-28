import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val signing = Properties().apply {
    val file = File(System.getProperty("user.home"), "Library/Application Support/LyricWall-signing-android/signing.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "app.lyricwall"
    compileSdk = 34

    defaultConfig {
        applicationId = "app.lyricwall"
        minSdk = 21
        targetSdk = 34
        versionCode = 3
        versionName = "1.1.1"
        resourceConfigurations += listOf("en", "ru")
    }

    signingConfigs {
        if (signing.containsKey("file")) create("own") {
            storeFile = File(signing.getProperty("file"))
            storePassword = signing.getProperty("password")
            keyAlias = signing.getProperty("alias")
            keyPassword = signing.getProperty("password")
        }
    }

    flavorDimensions += "car"
    productFlavors {
        create("phone") { dimension = "car" }
        create("embedded") {
            dimension = "car"
            minSdk = 29
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("own") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { buildConfig = true }
    testOptions { unitTests.isReturnDefaultValues = true }
    lint { disable += "Instantiatable" }
}

dependencies {
    implementation("androidx.car.app:app:1.7.0")
    "phoneImplementation"("androidx.car.app:app-projected:1.7.0")
    "embeddedImplementation"("androidx.car.app:app-automotive:1.7.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
