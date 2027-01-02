pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }

    resolutionStrategy.eachPlugin {
        if (requested.id.id == "com.android.library") {
            useModule("com.android.tools.build:gradle:${requested.version}")
        }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("com.android.library") version "9.3.1" apply false
}

include(":app")

// Keep the scanner, Room schema and migrations on the same upstream revision.
val echoAndroid = file("../third_party/echoandroid")
val echoAndroidCatalog = echoAndroid.resolve("gradle/libs.versions.toml")
check(echoAndroidCatalog.isFile) {
    "Initialize the ECHOAndroid source dependency with git submodule update --init."
}

// Apply the local media changes to cached copies so the pinned checkout stays clean.
val mediaPatches = listOf(
    file("patches/arm64-update.patch"),
    file("patches/local-scan.patch"),
    file("patches/playback-dsp.patch"),
    file("patches/mseb.patch"),
    file("patches/native-dsd.patch"),
    file("patches/playback-transitions.patch"),
    file("patches/shuffle.patch"),
    file("patches/track-tag-edit.patch"),
    file("patches/plugins.patch"),
    file("patches/plugin-playback.patch"),
    file("patches/cloud-library.patch"),
    file("patches/library-browse.patch"),
    file("patches/unified-search-relevance.patch"),
    file("patches/library-queue.patch"),
    file("patches/usb-pcm-upsampling.patch"),
    file("patches/lastfm-parity.patch"),
    file("patches/lastfm-playback.patch"),
    file("patches/lastfm-love-sql.patch"),
    file("patches/listening-host-pcm.patch"),
    file("patches/phone-catalog-sort.patch"),
    file("patches/auto-dsd.patch"),
    file("patches/extended-audio-formats.patch"),
    file("patches/strict-lossless-usb.patch"),
    file("patches/cd-image-cue.patch"),
    file("patches/wavpack-dsd.patch"),
    file("patches/collection-download.patch"),
    file("patches/dsp-spectrum.patch"),
    file("patches/folder-resume-source.patch"),
    file("patches/replaygain-and-lyric-identity.patch"),
    file("patches/online-lyrics-search.patch"),
    file("patches/stream-id3-replaygain.patch"),
    file("patches/folder-batch-repair.patch"),
    file("patches/m3u-order-and-occurrences.patch"),
    file("patches/partial-tag-save-recovery.patch"),
    file("patches/tag-playback-refresh.patch"),
    file("patches/pc-scan-parity.patch"),
    file("patches/manual-replaygain.patch"),
    file("patches/dsd-library-metadata.patch"),
    file("patches/mqa-library-tags.patch"),
    file("patches/replaygain-write-safety.patch"),
    file("patches/dsd-mqa-link-integrity.patch"),
    file("patches/tag-commit-conflicts.patch"),
    file("patches/dts-in-wave.patch"),
    file("patches/playlist-missing-repair.patch"),
    file("patches/radio-directory.patch"),
    file("patches/podcast-feed-limits.patch"),
    file("patches/mixed-lrc-spans.patch"),
    file("patches/word-timed-lyric-files.patch"),
    file("patches/spl-lyric-recovery.patch"),
    file("patches/lyrics-vocal-timing.patch"),
    file("patches/precise-release-date.patch"),
    file("patches/shared-media-compatibility.patch"),
    file("patches/album-tag-workflows.patch"),
    file("patches/local-file-move-recovery.patch"),
    file("patches/playlist-member-edits.patch"),
    file("patches/album-auto-grouping.patch"),
    file("patches/output-route-disconnect.patch"),
    file("patches/previous-track-recovery.patch"),
    file("patches/source-format-compatibility.patch"),
    file("patches/playback-preload.patch"),
    file("patches/podcast-hls.patch"),
    file("patches/playback-source-recovery.patch"),
    file("patches/playback-diagnostics.patch"),
    file("patches/audio-only-containers.patch"),
    file("patches/wavpack-correction.patch"),
    file("patches/audio-preferences-migration.patch"),
    file("patches/usb-transfer-recovery.patch"),
    file("patches/usb-feedback-clock.patch"),
    file("patches/playback-user-controls.patch"),
    file("patches/library-import-order.patch"),
    file("patches/android-fts-terms.patch"),
    file("patches/media-button-slots.patch"),
    file("patches/transition-codec-windows.patch"),
    file("patches/notification-lyrics-lines.patch"),
    file("patches/paged-playback.patch"),
    file("patches/local-scan-integrity.patch"),
    file("patches/library-recovery-sync.patch"),
    file("patches/mobile-recovery-visibility.patch"),
    file("patches/rescan-folder-artwork.patch"),
    file("patches/smart-outro-silence.patch"),
    file("patches/mobile-transfer-integrity.patch"),
    file("patches/lyrics-cue-program.patch"),
    file("patches/lyric-alignment.patch"),
    file("patches/mobile-playlists.patch"),
    file("patches/playback-queue-and-captions.patch"),
    file("patches/large-library.patch"),
    file("patches/library-care.patch"),
    file("patches/playlist-subscriptions.patch"),
    file("patches/playback-power-and-notifications.patch"),
)
val patchedModules = setOf("data", "model", "playback", "usb-audio", "plugin", "connect", "lyrics")
val scanRevision = providers.exec {
    workingDir(echoAndroid)
    commandLine("git", "rev-parse", "HEAD")
}.standardOutput.asText.get().trim()
fun prepareModules(modules: Set<String>, patches: List<File>, prefixName: String = ""): File {
    val patchDigest = java.security.MessageDigest.getInstance("SHA-256")
    patches.forEach { patchDigest.update(it.readBytes()) }
    val scanPatchHash = java.util.HexFormat.of().formatHex(patchDigest.digest())
    // The playback module also contains CMake sources. Keep Windows Ninja paths short.
    val scanCache = file(".gradle/ec").apply { mkdirs() }
    val patchedSource = scanCache.resolve("${prefixName}${scanRevision.take(8)}-${scanPatchHash.take(16)}")
    if (!patchedSource.isDirectory) {
        java.nio.channels.FileChannel.open(
            scanCache.resolve("prepare.lock").toPath(),
            java.nio.file.StandardOpenOption.CREATE,
            java.nio.file.StandardOpenOption.WRITE,
        ).use { channel ->
            channel.lock().use {
                if (!patchedSource.isDirectory) {
                    val staging = java.nio.file.Files.createTempDirectory(scanCache.toPath(), "patch-").toFile()
                    try {
                        for (module in modules) {
                            check(echoAndroid.resolve("core/$module").copyRecursively(staging.resolve("core/$module")))
                        }
                        if ("playback" in modules) {
                            val script = "scripts/build-ffmpeg.py"
                            echoAndroid.resolve(script).copyTo(staging.resolve(script))
                        }
                        val repository = settingsDir.parentFile
                        val prefix = staging.relativeTo(repository).invariantSeparatorsPath
                        for (patch in patches) {
                            providers.exec {
                                workingDir(repository)
                                commandLine("git", "apply", "--directory=$prefix", patch.absolutePath)
                            }.result.get().assertNormalExitValue()
                        }
                        if ("playback" in modules) {
                            val launcher = staging.resolve("core/playback/scripts/build-ffmpeg-wsl.sh")
                            launcher.writeText(launcher.readText().replace("\r\n", "\n"))
                        }
                        // Windows file watchers can briefly hold a freshly patched file open.
                        var attempts = 0
                        while (true) {
                            try {
                                java.nio.file.Files.move(staging.toPath(), patchedSource.toPath())
                                break
                            } catch (error: java.nio.file.AccessDeniedException) {
                                if (++attempts >= 6) throw error
                                Thread.sleep(100L shl (attempts - 1))
                            }
                        }
                    } finally {
                        staging.deleteRecursively()
                    }
                }
            }
        }
    }
    return patchedSource
}
val patchedSource = prepareModules(patchedModules, mediaPatches)
gradle.beforeProject {
    if (path == ":") extensions.extraProperties["echoPhoneWireSource"] = patchedSource.resolve("core/connect/src/main/java")
}
val listeningSource = prepareModules(setOf("listening"), listOf(file("patches/listening.patch")), "lt-")

dependencyResolutionManagement {
    versionCatalogs {
        create("libs") {
            from(files(echoAndroidCatalog))
            // Both Android application and library projects must use the host AGP.
            version("agp", "9.3.1")
        }
    }
}

include(":core")
project(":core").projectDir = echoAndroid.resolve("core")
for (module in listOf("model", "i18n", "smb", "data", "lyrics", "usb-audio", "playback", "plugin", "listening")) {
    val path = ":core:$module"
    include(path)
    val source = when (module) {
        "listening" -> listeningSource
        in patchedModules -> patchedSource
        else -> echoAndroid
    }
    project(path).projectDir = source.resolve("core/$module")
}
