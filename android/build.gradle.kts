group = "com.anilcancakir.magic_camera"
version = "1.0.1"

buildscript {
    val kotlinVersion = "2.2.0"

    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:8.12.1")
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

val agpMajor = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt()

// AGP 9 provides Kotlin support natively unless the consuming app opts out with
// android.builtInKotlin=false, which is what `flutter create` writes by default.
// Older hosts (AGP 8, Flutter before 3.44) need the Kotlin plugin applied here.
val builtInKotlinEnabled =
    agpMajor >= 9 &&
        (providers.gradleProperty("android.builtInKotlin").orNull?.toBoolean() ?: true)

if (!builtInKotlinEnabled) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

project.extensions.configure(org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension::class.java) {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "com.anilcancakir.magic_camera"

    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    testOptions {
        // LinksTest prints how long a frame takes.
        unitTests.all { it.testLogging.showStandardStreams = true }
    }
}

/**
 * The configuration of a library that the app switches on with [property] in
 * its `gradle.properties`. Without that the package compiles against it and the
 * app ships without it.
 */
fun optional(property: String): String {
    val isOn = providers.gradleProperty(property).orNull.toBoolean()

    return if (isOn) "implementation" else "compileOnly"
}

dependencies {
    val cameraX = "1.7.0"

    implementation("androidx.camera:camera-core:$cameraX")
    implementation("androidx.camera:camera-camera2:$cameraX")
    implementation("androidx.camera:camera-lifecycle:$cameraX")
    implementation("androidx.camera:camera-video:$cameraX")
    // CameraX brings it, but not for compiling.
    implementation("androidx.exifinterface:exifinterface:1.4.2")

    add(optional("magic_camera.codes"), "com.google.mlkit:barcode-scanning:17.3.0")
    add(optional("magic_camera.labels"), "com.google.mlkit:image-labeling:17.0.9")
    add(optional("magic_camera.model"), "com.google.mlkit:image-labeling-custom:17.0.3")
    add(optional("magic_camera.text"), "com.google.mlkit:text-recognition:16.0.1")
    // LiteRT's Java interpreter: its 2.x Kotlin interface needs a newer Kotlin than this build's.
    val liteRt = "1.4.2"
    add(optional("magic_camera.objects"), "com.google.ai.edge.litert:litert:$liteRt")
    add(optional("magic_camera.objects"), "com.google.ai.edge.litert:litert-gpu:$liteRt")

    testImplementation("junit:junit:4.13.2")
}
