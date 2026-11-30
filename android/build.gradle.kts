group = "com.adfusion.ad_fusion"
version = "1.0.0"

buildscript {
    val kotlinVersion = "2.4.0"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.1.0")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "com.adfusion.ad_fusion"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("proguard-rules.pro")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// ---------------------------------------------------------------------------
// Ad network SDKs. Every SDK is included by default. To drop one you don't use
// (smaller APK, and for AdMob no App ID needed in the manifest), add to your
// app's android/gradle.properties, e.g.:
//     adFusion.exclude.meta=true
// Valid names: admob, meta, unity, liftoff.
// You can also pin a different SDK version, e.g.:
//     adFusion.version.admob=25.5.0
// ---------------------------------------------------------------------------
val adSdks = linkedMapOf(
    "admob" to "com.google.android.gms:play-services-ads",
    "meta" to "com.facebook.android:audience-network-sdk",
    "unity" to "com.unity3d.ads:unity-ads",
    "liftoff" to "com.vungle:vungle-ads",
)
val adSdkVersions = mapOf(
    "admob" to "25.5.0",
    "meta" to "6.22.1",
    "unity" to "4.22.0",
    "liftoff" to "7.8.1",
)

fun adFusionProperty(name: String): String? =
    (rootProject.findProperty(name) ?: project.findProperty(name))?.toString()

dependencies {
    adSdks.forEach { (id, coordinates) ->
        val version = adFusionProperty("adFusion.version.$id") ?: adSdkVersions.getValue(id)
        val excluded = adFusionProperty("adFusion.exclude.$id")?.toBoolean() ?: false
        if (excluded) {
            // Compile against the SDK but do not ship it; the plugin detects
            // the missing SDK at runtime and skips that network.
            compileOnly("$coordinates:$version")
        } else {
            implementation("$coordinates:$version")
        }
    }
}
