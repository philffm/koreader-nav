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
        applicationId = "eu.byphil.velin"
        minSdk = 26
        targetSdk = 35
        versionCode = 4
        versionName = "0.2.1"
    }

    // "full" is the GitHub build with the SOS texts. "play" is the Google Play build until the SMS permission
    // declaration is approved: SEND_SMS is removed from its manifest (src/play) and the SOS setup page is hidden.
    flavorDimensions += "dist"
    productFlavors {
        create("full") {
            dimension = "dist"
            buildConfigField("boolean", "SMS_SOS", "true")
        }
        create("play") {
            dimension = "dist"
            buildConfigField("boolean", "SMS_SOS", "false")
        }
    }
    buildFeatures { buildConfig = true }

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

// The phone's ride view runs the e-reader's own display logic and uses its icons: copied in before each build
// into app/src/main/assets/web (git-ignored), so there is one navstate.lua and one set of icons in the repository.
val syncWebAssets by tasks.registering(Copy::class) {
    val plugin = File(rootProject.projectDir.parentFile, "koreader/ridedisplay.koplugin")
    from(plugin) { include("navstate.lua") }
    from(File(plugin, "icons")) { into("icons") }
    into(File(projectDir, "src/main/assets/web"))
}
tasks.named("preBuild") { dependsOn(syncWebAssets) }

dependencies {
    implementation("com.google.android.material:material:1.12.0")
}
