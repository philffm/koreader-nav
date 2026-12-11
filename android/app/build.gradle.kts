import java.util.Properties

plugins {
    id("com.android.application")
}

// Release signing key, kept outside the repository. Without it, release builds are unsigned.
val signing = Properties().apply {
    val f = File(System.getProperty("user.home"), ".gradle/ridelink-signing.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "dev.ridelink"
    compileSdk = 35

    defaultConfig {
        applicationId = "dev.ridelink"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
    }

    signingConfigs {
        if (signing.containsKey("storeFile")) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("password")
                keyAlias = "ridelink"
                keyPassword = signing.getProperty("password")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("com.google.android.material:material:1.12.0")
}
