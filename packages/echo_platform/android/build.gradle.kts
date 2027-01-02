import javax.inject.Inject

plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "app.echo.platform"
    compileSdk = 37
    ndkVersion = "27.2.12479018"

    buildFeatures { buildConfig = true }
    externalNativeBuild.cmake {
        path = file("src/main/cpp/CMakeLists.txt")
        version = "3.22.1"
    }
    defaultConfig {
        minSdk = 26
        consumerProguardFiles("lyric-rules.pro")
        externalNativeBuild.cmake.arguments += "-DANDROID_STL=c++_static"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        val lastFmKey = providers.gradleProperty("ECHO_LASTFM_API_KEY")
            .orElse(providers.environmentVariable("ECHO_LASTFM_API_KEY")).orNull.orEmpty().trim()
        val lastFmSecret = providers.gradleProperty("ECHO_LASTFM_API_SECRET")
            .orElse(providers.environmentVariable("ECHO_LASTFM_API_SECRET")).orNull.orEmpty().trim()
        val identity = Regex("[a-fA-F0-9]{32}")
        check((lastFmKey.isEmpty() && lastFmSecret.isEmpty()) ||
            (identity.matches(lastFmKey) && identity.matches(lastFmSecret))) {
            "Last.fm build credentials must be configured as a key and secret pair."
        }
        buildConfigField("String", "ECHO_LASTFM_API_KEY", "\"$lastFmKey\"")
        buildConfigField("String", "ECHO_LASTFM_API_SECRET", "\"$lastFmSecret\"")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("org.pytorch:executorch-android:1.5.1")
    implementation(project(":core:data"))
    implementation(project(":core:listening"))
    implementation(project(":core:lyrics"))
    implementation(project(":core:plugin"))
    implementation(project(":core:model"))
    implementation(project(":core:playback"))
    implementation(project(":core:smb"))
    implementation(libs.smbj)
    implementation(libs.androidx.media3.common)
    implementation(libs.androidx.media3.session)
    implementation(libs.androidx.datastore.preferences)
    implementation("androidx.media3:media3-datasource-okhttp:${libs.versions.media3.get()}")
    implementation("com.google.android.gms:play-services-auth:22.0.0")
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation("org.bouncycastle:bcpkix-jdk18on:1.79")
    testImplementation(libs.junit)
    testImplementation(libs.json)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation(libs.androidx.media3.exoplayer)
}

// Build the phone HTTP protocol sources with the same patches as the catalog model and data.
val echoAndroid = rootProject.layout.projectDirectory.dir("../third_party/echoandroid")
abstract class PhoneWireSources : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val upstream: ConfigurableFileCollection

    @get:OutputDirectory
    abstract val outputDirectory: DirectoryProperty

    @get:Inject
    abstract val fileSystem: FileSystemOperations

    @TaskAction
    fun copySources() {
        fileSystem.sync {
            from(upstream)
            into(outputDirectory)
            filesMatching("**/ListenBrainzController.kt") {
                filter { line ->
                    if (line == "package app.echo.android") "$line\n\nimport app.echo.platform.R" else line
                }
            }
            filesMatching("**/EchoScrobbleSession.kt") {
                filter { line ->
                    when (line.trim()) {
                        "private val settingsStore = app.echo.android.data.EchoSettingsStore(context)" ->
                            "$line\n    private val connectivity = context.getSystemService(ConnectivityManager::class.java)"
                        "val connectivity = context.getSystemService(ConnectivityManager::class.java)" -> ""
                        "invalidSession = { credentials ->" ->
                            "        canSend = { connectivity?.activeNetwork != null },\n$line"
                        "lastFm.start(settings, playback)" -> "        lastFm.start(settings, surface)"
                        else -> line.replace("LastFmScrobbleController(", "app.echo.platform.MobileLastFmController(")
                    }
                }
            }
            filesMatching("**/EchoScrobbleOutbox.kt") {
                filter { line ->
                    when (line.trim()) {
                        "private val shouldRetry: (Throwable) -> Boolean = { true }," ->
                            "$line\n    private val claimBeforeSend: Boolean = false,\n    private val canSend: () -> Boolean = { true },"
                        "val result = submit(owner.credentials, next)" ->
                            """
                            if (!canSend()) { wake.receive(); continue }
                            if (claimBeforeSend) {
                                store.acknowledge(next.key)
                                // An earlier build could already have transmitted a failed request.
                                if (next.failures > 0) continue
                            }
                            val result = submit(owner.credentials, next)
                            """.trimIndent().prependIndent("                        ")
                        "if (shouldRetry(error)) {" -> line.replace("shouldRetry(error)", "!claimBeforeSend && shouldRetry(error)")
                        else -> line
                    }
                }
            }
            filesMatching("**/EchoLibraryPlaybackCatalog.kt") {
                var inLegacyFavoriteWriteback = false
                filter { line ->
                    val content = line.trim()
                    when {
                        content.startsWith("if (id.startsWith(\"subsonic:\")) return@withContext try") -> {
                            inLegacyFavoriteWriteback = true
                            "        if (id.startsWith(\"subsonic:\")) return@withContext null"
                        }
                        inLegacyFavoriteWriteback && content == "val dao = database.playlistDao()" -> {
                            inLegacyFavoriteWriteback = false
                            line
                        }
                        inLegacyFavoriteWriteback -> ""
                        content.startsWith("private val remoteWriteback") ||
                            content.startsWith("private val remoteFavoriteMutation") ||
                            content.startsWith("val echoApp =") ||
                            content.startsWith("val linked = echoApp") ||
                            content.startsWith("?.client?.status?.value?.connectionState") ||
                            content == "val settings = app.echo.android.data.EchoSettingsStore(context.applicationContext).appSettings.first()" -> ""
                        content.startsWith("app.echo.android.trackVersionSourceReadiness(") -> "                { false })"
                        content == "import app.echo.android.feature.library.R as LibraryR" -> "import app.echo.platform.R as LibraryR"
                        content == "import app.echo.android.R as AppR" -> "import app.echo.platform.R as AppR"
                        else -> line.replace("AppR.string.app_name", "AppR.string.echo_media_catalog_title")
                    }
                }
            }
        }
    }
}

val phoneConnectSource = rootProject.extra["echoPhoneWireSource"] as File
val phoneWireSources = tasks.register<PhoneWireSources>("preparePhoneWireSources") {
    outputDirectory.set(layout.buildDirectory.dir("generated/echo-phone-wire"))
    upstream.from(fileTree(phoneConnectSource).matching {
        include(
            "**/EchoLinkCastServer.kt",
            "**/EchoLinkCastPolicy.kt",
            "**/EchoLinkCastFormat.kt",
            "**/EchoLinkLanAddresses.kt",
            "**/EchoLinkSourceRange.kt",
            "**/EchoPhoneLibraryRoutes.kt",
            "**/EchoPhoneLyricsPayload.kt",
            "**/EchoLibrarySyncSession.kt",
            "**/EchoSyncStateCodec.kt",
            "**/EchoPersonalStateCodec.kt",
            // DLNA / Chromecast 投放：发现、SOAP 控制、Cast v2 协议与跟随策略。
            "**/EchoDlnaClient.kt",
            "**/EchoDlnaDidl.kt",
            "**/EchoDlnaSoap.kt",
            "**/EchoDlnaCastPolicy.kt",
            "**/EchoLanRendererBrowser.kt",
            "**/EchoLanRendererPolicy.kt",
            "**/EchoLanCastFollowPolicy.kt",
            "**/EchoChromecastClient.kt",
            "**/EchoChromecastCastPolicy.kt",
            "**/EchoCastProtocol.kt",
            "**/EchoCastStatus.kt",
            "**/EchoWifiTransferAddresses.kt",
            "**/EchoWifiTransferServer.kt",
            "**/EchoLocalNetworkAccess.kt",
        )
    })
    upstream.from(echoAndroid.dir("app/src/main/java").asFileTree.matching {
        include(
            "**/EchoPhoneArtworkOpener.kt", "**/LocalLyricsSidecarReader.kt",
            "**/LyricsSidecarLocation.kt", "**/ImportedLyricsStore.kt",
            "**/EchoScrobbleSession.kt", "**/EchoScrobbleOutbox.kt",
            "**/LastFmScrobbleRules.kt",
            "**/LastFmLibrarySession.kt", "**/ListenBrainzController.kt",
            "**/EchoLibraryPlaybackCatalog.kt", "**/WifiTransferSession.kt",
            "**/NfcMusicController.kt", "**/NfcMusicLibrary.kt", "**/NfcMusicTag.kt", "**/NfcMusicWriter.kt",
        )
    })
}

val wifiTransferAssets = tasks.register<PhoneWireSources>("prepareWifiTransferAssets") {
    outputDirectory.set(layout.buildDirectory.dir("generated/echo-wifi-transfer-assets"))
    upstream.from(echoAndroid.file("core/connect/src/main/assets/echo-wifi-transfer.html"))
}

androidComponents {
    onVariants { variant ->
        variant.sources.kotlin?.addGeneratedSourceDirectory(phoneWireSources, PhoneWireSources::outputDirectory)
        variant.sources.assets?.addGeneratedSourceDirectory(wifiTransferAssets, PhoneWireSources::outputDirectory)
    }
}
