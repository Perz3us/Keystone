// Copyright (C) 2026 The Keystone authors
// SPDX-License-Identifier: GPL-3.0-or-later

import com.android.build.gradle.internal.api.ApkVariantOutputImpl
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProps = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.reader().use { load(it) }
}

fun signingValue(propName: String, envName: String): String? =
    (signingProps.getProperty(propName) ?: System.getenv(envName))?.takeIf { it.isNotEmpty() }

android {
    namespace = "com.perz3us.keystone"
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    defaultConfig {
        applicationId = "com.perz3us.keystone"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resourceConfigurations += "en"
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    buildFeatures.resValues = true

    flavorDimensions += "version"
    productFlavors {
        create("community") {
            dimension = "version"
            applicationId = "com.perz3us.keystone"
        }
    }

    val storePath = signingValue("storeFile", "KEYSTORE_PATH")
    val storePassword = signingValue("storePassword", "KEYSTORE_PASSWORD")
    val keyAlias = signingValue("keyAlias", "KEY_ALIAS")
    val keyPassword = signingValue("keyPassword", "KEY_PASSWORD")
    val releaseSigned = listOf(storePath, storePassword, keyAlias, keyPassword).all { it != null }

    if (releaseSigned) {
        signingConfigs.create("release") {
            storeFile = file(storePath!!)
            this.storePassword = storePassword
            this.keyAlias = keyAlias
            this.keyPassword = keyPassword
        }
    }

    buildTypes {
        release {
            if (releaseSigned) signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    bundle {
        language.enableSplit = false
        density.enableSplit = true
        abi.enableSplit = true
    }

    packaging.resources.excludes += listOf(
        "META-INF/DEPENDENCIES",
        "META-INF/LICENSE",
        "META-INF/LICENSE.txt",
        "META-INF/license.txt",
        "META-INF/NOTICE",
        "META-INF/NOTICE.txt",
        "META-INF/notice.txt",
        "META-INF/ASL2.0",
        "META-INF/*.kotlin_module",
    )
}

kotlin.compilerOptions.jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.core:core:1.13.1")
}

flutter.source = "../.."

// Every split APK keeps the base version code, so the universal and per-ABI builds can replace each other.
android.applicationVariants.configureEach {
    val baseCode = versionCode
    outputs.forEach { (it as ApkVariantOutputImpl).versionCodeOverride = baseCode }
}

// `flutter run` expects app-debug.apk, while the flavor build writes app-community-debug.apk.
val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
val exposeDebugApk by tasks.registering(Copy::class) {
    from(flutterApkDir.map { it.file("app-community-debug.apk") })
    from(layout.buildDirectory.file("outputs/apk/community/debug/app-community-debug.apk"))
    into(flutterApkDir)
    rename { "app-debug.apk" }
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
}

tasks.configureEach {
    if (name == "assembleDebug") finalizedBy(exposeDebugApk)
}
