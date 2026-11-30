// Copyright (C) 2026 The Keystone authors
// SPDX-License-Identifier: GPL-3.0-or-later

pluginManagement {
    val flutterSdk = java.util.Properties()
        .apply { file("local.properties").reader().use { load(it) } }
        .getProperty("flutter.sdk")
    require(flutterSdk != null) { "flutter.sdk is missing from local.properties" }

    includeBuild("$flutterSdk/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.2.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")
