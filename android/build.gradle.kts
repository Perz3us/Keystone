// Copyright (C) 2026 The Keystone authors
// SPDX-License-Identifier: GPL-3.0-or-later

val sharedBuildRoot: Directory = rootProject.layout.projectDirectory.dir("../build")

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.layout.buildDirectory.set(sharedBuildRoot)

subprojects {
    layout.buildDirectory.set(sharedBuildRoot.dir(name))
}

subprojects {
    evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
