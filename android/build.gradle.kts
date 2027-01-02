allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val subprojectBuildPath = if (project.path in setOf(":core:data", ":core:model", ":core:playback", ":core:plugin", ":core:lyrics")) {
        // Kotlin's incremental cache contains absolute paths from the selected source snapshot.
        val snapshot = project.projectDir.parentFile.parentFile.name
        val key = java.util.UUID.nameUUIDFromBytes(snapshot.toByteArray()).toString().take(8)
        val prefix = if (project.name == "plugin") "plugin" else project.name.first().toString()
        "$prefix-$key"
    } else {
        project.name
    }
    val newSubprojectBuildDir: Directory = newBuildDir.dir(subprojectBuildPath)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
    // Kotlin cannot store WebView plugin sources relative to a different Windows drive.
    if (name == "webview_flutter_android" &&
        projectDir.toPath().root != rootDir.toPath().root
    ) {
        // AGP's built-in Kotlin configures the variant tasks during project evaluation.
        val webViewCompiles = tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>()
        gradle.projectsEvaluated {
            webViewCompiles.configureEach {
                incremental = false
            }
        }
    }
}
// These Flutter adapters ship JVM sources and inherit a newer default NDK.
// Keep them on the toolchain used by JNI, playback and the CI build.
subprojects {
    val jniPlugin = name in setOf("jni", "jni_flutter")
    if (jniPlugin || name in setOf("integration_test", "webview_flutter_android")) {
        plugins.withId("com.android.library") {
            extensions.getByType<com.android.build.api.variant.LibraryAndroidComponentsExtension>()
                .finalizeDsl {
                    if (jniPlugin && it.namespace.isNullOrBlank()) {
                        it.namespace = "com.github.dart_lang.$name"
                    }
                    it.ndkVersion = "27.2.12479018"
                }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

project(":core:playback") {
    tasks.matching { it.name == "buildFfmpeg" }.configureEach {
        inputs.file(rootProject.file("../third_party/echoandroid/scripts/build-ffmpeg.py"))
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
