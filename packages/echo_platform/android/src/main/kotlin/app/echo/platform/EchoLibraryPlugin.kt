package app.echo.platform

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.IntentSender
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import app.echo.android.connect.echoAddressNeedsLocalNetworkAccess
import app.echo.android.connect.hasEchoLocalNetworkAccess
import app.echo.android.data.EmbeddedTagWriteResult
import app.echo.android.data.EchoSearchHistoryStore
import app.echo.android.data.toEchoTrack
import app.echo.android.lyrics.EchoLyricsSearchRequest
import app.echo.android.playback.EchoCloudPlayback
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.platform.widget.EchoWidgetChannel
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class EchoLibraryPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler, PluginRegistry.ActivityResultListener, PluginRegistry.RequestPermissionsResultListener {
    private lateinit var library: LocalLibrary
    private lateinit var appContext: android.content.Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private lateinit var homeEvents: EventChannel
    private lateinit var pairingEvents: EventChannel
    private var pairingSink: EventChannel.EventSink? = null
    private var pendingPairingLink: String? = null
    private var homeSubscription: Job? = null
    private lateinit var playback: EchoPlaybackChannel
    private lateinit var listening: EchoListeningChannel
    private lateinit var lyricsPresentation: EchoLyricsPresentation
    private lateinit var scrobble: EchoScrobbleChannel
    private lateinit var systemAudio: SystemAudioFiles
    private lateinit var shortcuts: EchoCollectionShortcuts
    private lateinit var updates: EchoAppUpdates
    private lateinit var links: EchoExternalLinks
    private lateinit var plugins: EchoPluginsChannel
    private lateinit var broadcast: EchoBroadcastChannel
    private lateinit var cloud: EchoCloudChannel
    private lateinit var linkCredentials: EchoLinkCredentials
    private lateinit var linkDiscovery: EchoLinkDiscovery
    private lateinit var phoneLibrary: EchoPhoneLibraryChannel
    private lateinit var lanCast: EchoCastChannel
    private lateinit var songFiles: EchoSongFilesChannel
    private lateinit var wifiTransfers: EchoWifiTransferChannel
    private lateinit var nfcMusic: EchoNfcMusicChannel
    private lateinit var listeningHost: EchoListeningHostChannel
    private lateinit var widgets: EchoWidgetChannel
    private lateinit var volumeKeys: EchoUsbVolumeKeys
    private lateinit var channelTestTone: EchoChannelTestTone
    private lateinit var scope: CoroutineScope
    private var activityBinding: ActivityPluginBinding? = null
    private var previousBarBehavior: Int? = null
    private var subscription: Job? = null
    private val searchWindows = mutableMapOf<Int, Job>()
    private lateinit var searchHistory: EchoSearchHistoryStore
    private var pendingPicker: MethodChannel.Result? = null
    private var filePlaylistName: String? = null
    private var filePlaylistId: String? = null
    private var folderAction: (suspend (Uri, Int) -> Any?)? = null
    private var documentAction: (suspend (Uri) -> Any?)? = null
    private var pendingPermission: MethodChannel.Result? = null
    private var audioNeedsSettingsAfterDenial: Boolean? = null
    private var autoScanRequested = false
    private var incomingRequest: Job? = null
    private val albumGainRequests = mutableMapOf<String, Job>()
    private val incoming = PluginRegistry.NewIntentListener { intent ->
        nfcMusic.open(intent) || receivePairingLink(intent) || openListeningInvite(intent) || playShortcut(intent) || openAudio(intent)
    }
    private var pendingTagConsent: CompletableDeferred<Boolean>? = null

    @UnstableApi
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        library = LocalLibrary.get(appContext)
        searchHistory = EchoSearchHistoryStore(binding.applicationContext)
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        val broadcastLibrary = EchoBroadcastLibrary.get(binding.applicationContext)
        val cloudLibrary = MobileCloudLibrary.get(binding.applicationContext)
        EchoCloudPlayback.dataSourceFactory = DataSource.Factory { CloudMediaDataSource(binding.applicationContext, cloudLibrary) }
        cloud = EchoCloudChannel(cloudLibrary, binding.binaryMessenger, scope) { activityBinding?.activity }
        playback = EchoPlaybackChannel(binding.applicationContext, binding.binaryMessenger, library, broadcastLibrary)
        channelTestTone = EchoChannelTestTone(binding.applicationContext, binding.binaryMessenger)
        scrobble = EchoScrobbleChannel(binding.applicationContext, binding.binaryMessenger, scope)
        lyricsPresentation = EchoLyricsPresentation(binding.applicationContext, binding.binaryMessenger, scope) {
            activityBinding?.activity
        }
        listening = EchoListeningChannel(binding.applicationContext, binding.binaryMessenger, scope,
            outputAllowed = { !EchoPlaybackOutput.get(binding.applicationContext).exclusive },
            pauseLocal = playback::pauseForRoom)
        playback.onLocalPlayingChanged = listening::localPlaybackChanged
        systemAudio = SystemAudioFiles(binding.applicationContext, library)
        shortcuts = EchoCollectionShortcuts(binding.applicationContext)
        nfcMusic = EchoNfcMusicChannel(binding.applicationContext, binding.binaryMessenger, scope, library, playback)
        updates = EchoAppUpdates(binding.applicationContext, binding.binaryMessenger, scope) { activityBinding?.activity }
        links = EchoExternalLinks(binding.applicationContext, binding.binaryMessenger) { activityBinding?.activity }
        broadcast = EchoBroadcastChannel(broadcastLibrary, binding.binaryMessenger, scope)
        plugins = EchoPluginsChannel(binding.applicationContext, binding.binaryMessenger, scope, library, playback) {
            activityBinding?.activity
        }
        linkCredentials = EchoLinkCredentials(binding.applicationContext, binding.binaryMessenger, scope)
        linkDiscovery = EchoLinkDiscovery(binding.applicationContext, binding.binaryMessenger)
        phoneLibrary = EchoPhoneLibraryChannel(binding.applicationContext, library, binding.binaryMessenger, scope)
        lanCast = EchoCastChannel(binding.applicationContext, library, binding.binaryMessenger, scope,
            selectQueue = playback::lanCastQueue)
        songFiles = EchoSongFilesChannel(binding.applicationContext, library, binding.binaryMessenger, scope)
        wifiTransfers = EchoWifiTransferChannel(binding.applicationContext, binding.binaryMessenger, scope, library) { result, picked ->
            chooseFolder(result) { uri, _ -> picked(uri); null }
        }
        listeningHost = EchoListeningHostChannel(binding.applicationContext, binding.binaryMessenger, scope)
        widgets = EchoWidgetChannel(binding.applicationContext, binding.binaryMessenger)
        volumeKeys = EchoUsbVolumeKeys(binding.applicationContext, binding.binaryMessenger)
        methods =MethodChannel(binding.binaryMessenger, "app.echo.platform/library").also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, "app.echo.platform/library/progress").also { it.setStreamHandler(this) }
        pairingEvents = EventChannel(binding.binaryMessenger, "app.echo.platform/link/pairing").also { channel ->
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    pairingSink = sink
                    deliverPairingLink()
                }

                override fun onCancel(arguments: Any?) {
                    pairingSink = null
                }
            })
        }
        homeEvents = EventChannel(binding.binaryMessenger, "app.echo.platform/library/home").also { channel ->
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    homeSubscription?.cancel()
                    homeSubscription = scope.launch { library.collections.homeChanges.collect { sink.success(null) } }
                }

                override fun onCancel(arguments: Any?) {
                    homeSubscription?.cancel()
                    homeSubscription = null
                }
            })
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channelTestTone.close()
        nfcMusic.close()
        listeningHost.close()
        wifiTransfers.close()
        scrobble.close()
        lyricsPresentation.close()
        plugins.close()
        updates.close()
        links.close()
        playback.onLocalPlayingChanged = null
        listening.close()
        playback.close()
        broadcast.close()
        cloud.close()
        linkCredentials.close()
        linkDiscovery.close()
        phoneLibrary.close()
        lanCast.close()
        songFiles.close()
        widgets.close()
        volumeKeys.close()
        detachActivity(keepRequests = false)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        homeEvents.setStreamHandler(null)
        pairingEvents.setStreamHandler(null)
        pairingSink = null
        pendingPairingLink = null
        homeSubscription?.cancel()
        onCancel(null)
        scope.cancel()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
        binding.addOnNewIntentListener(incoming)
        if (autoScanRequested) library.setAutoScan(true)
        val activity = binding.activity
        nfcMusic.attach(activity)
        if (nfcMusic.open(activity.intent) || receivePairingLink(activity.intent) || openListeningInvite(activity.intent) ||
            playShortcut(activity.intent) || openAudio(activity.intent)) {
            // Consume the launch input once, including if Android recreates the Activity.
            activity.intent = Intent(activity, activity.javaClass).setAction(Intent.ACTION_MAIN)
        }
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detachActivity(keepRequests = true)
    override fun onDetachedFromActivity() = detachActivity(keepRequests = false)

    fun adjustCastVolume(delta: Float): Boolean = ::lanCast.isInitialized && lanCast.adjustVolume(delta)

    fun usbVolumeKeyDown(keyCode: Int, repeat: Int): Boolean = ::volumeKeys.isInitialized && volumeKeys.down(keyCode, repeat)

    fun usbVolumeKeyUp(keyCode: Int): Boolean = ::volumeKeys.isInitialized && volumeKeys.up(keyCode)

    private fun openListeningInvite(intent: Intent?): Boolean {
        val uri = intent?.takeIf { it.action == Intent.ACTION_VIEW }?.data ?: return false
        if (uri.scheme != "echo-listen" || listeningHost.active) return false
        return listening.openLanInvite(uri.toString())
    }

    private fun receivePairingLink(intent: Intent?): Boolean {
        val uri = intent?.takeIf { it.action == Intent.ACTION_VIEW }?.data ?: return false
        if (uri.scheme != "echo" || uri.host != "pair") return false
        val address = uri.toString()
        if (address.length <= 8192) {
            pendingPairingLink = address
            deliverPairingLink()
        }
        return true
    }

    private fun deliverPairingLink() {
        val sink = pairingSink ?: return
        val address = pendingPairingLink ?: return
        pendingPairingLink = null
        sink.success(address)
    }

    private fun playShortcut(intent: Intent?): Boolean {
        val collection = shortcuts.requestedCollection(intent) ?: return false
        incomingRequest?.cancel()
        incomingRequest = scope.launch {
            try {
                val ids = library.playbackCatalog.playableQueue(collection).map { it.mediaId }
                val tracks = library.queueTracks(ids)
                if (tracks.isEmpty()) throw LibraryFailure("trackMissing", "The collection is unavailable")
                playback.playOpenedFiles(tracks, collection = true)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                android.widget.Toast.makeText(systemAudio.context, R.string.echo_open_audio_failed,
                    android.widget.Toast.LENGTH_SHORT).show()
            }
        }
        return true
    }

    private fun openAudio(intent: Intent?): Boolean {
        val files = runCatching { intent?.let(systemAudio::filesFromIntent) }.getOrNull().orEmpty()
        if (files.isEmpty()) return false
        incomingRequest?.cancel()
        incomingRequest = scope.launch {
            try {
                val tracks = systemAudio.resolve(files, intent?.flags ?: 0)
                if (tracks.isEmpty()) throw LibraryFailure("unreadableAudio", "Could not open audio")
                playback.playOpenedFiles(tracks)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                android.widget.Toast.makeText(
                    systemAudio.context, R.string.echo_open_audio_failed, android.widget.Toast.LENGTH_SHORT,
                ).show()
            }
        }
        return true
    }

    private fun detachActivity(keepRequests: Boolean) {
        channelTestTone.stop()
        nfcMusic.detach()
        activityBinding?.removeActivityResultListener(this)
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding?.removeOnNewIntentListener(incoming)
        previousBarBehavior = null
        activityBinding = null
        library.setAutoScan(false)
        if (keepRequests) return
        autoScanRequested = false
        plugins.detachActivity()
        cloud.detachActivity()
        pendingPicker?.error("activityUnavailable", "The system picker was closed", null)
        pendingPermission?.error("activityUnavailable", "The permission request was closed", null)
        pendingTagConsent?.completeExceptionally(LibraryFailure("activityUnavailable", "The write request was closed"))
        pendingPicker = null
        documentAction = null
        folderAction = null
        pendingPermission = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "playerStatusBar" -> {
                val activity = activityForRequest(result) ?: return
                val window = activity.window
                val bars = androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)
                val status = androidx.core.view.WindowInsetsCompat.Type.statusBars()
                if (call.argument<Boolean>("hide") == true) {
                    if (previousBarBehavior == null) previousBarBehavior = bars.systemBarsBehavior
                    bars.systemBarsBehavior =
                        androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    bars.hide(status)
                } else {
                    bars.show(status)
                    previousBarBehavior?.let { bars.systemBarsBehavior = it }
                    previousBarBehavior = null
                }
                result.success(null)
            }
            "readLegacyFolderWatch" -> reply(result) { library.readLegacyFolderWatch() }
            "readLegacyMseb" -> reply(result) { library.readLegacyMseb() }
            "readLegacyAudioSettings" -> reply(result) { library.readLegacyAudioSettings() }
            "hideTrack" -> reply(result) {
                val hidden = library.tools.hide(requireNotNull(call.argument("id")))
                if (hidden.isNotEmpty()) playback.removeHiddenTracks(hidden)
                hidden.size
            }
            "hiddenTracks", "restoreHiddenTrack", "restoreAllHiddenTracks", "trackRating", "setTrackRating",
            "trackBookmarks", "editTrackBookmark", "searchMoments", "trackClips", "saveTrackClip", "deleteTrackClip", "saveSmartPlaylist", "smartPlaylistRule", "pinSmartPlaylist", "copyPlaylist", "inspectFiles", "repairTrack", "removeMissingPlaylistTrack", "trackVersions", "preferVersion" ->
                reply(result) { library.tools.call(call) }
            "repairDocument" -> pickDocument(result, "audio/*", null) { uri ->
                library.tools.repairDocument(requireNotNull(call.argument<String>("id")), uri)
                true
            }
            "previewFolderRepair" -> chooseFolder(result) { uri, _ ->
                library.tools.folderRepair.plan(requireNotNull(call.argument<String>("oldFolder")), uri)
            }
            "applyFolderRepair" -> reply(result, permissionError = "folderPermission") {
                library.tools.folderRepair.apply(requireNotNull(call.argument<String>("token")))
            }
            "createFilePlaylist" -> {
                val folder = call.argument<Boolean>("folder") == true
                val intent = Intent(if (folder) Intent.ACTION_OPEN_DOCUMENT_TREE else Intent.ACTION_OPEN_DOCUMENT).apply {
                    if (!folder) {
                        type = "audio/*"
                        addCategory(Intent.CATEGORY_OPENABLE)
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                launchPicker(result, if (folder) FILE_TREE else FILE_DOCUMENTS, intent)
                if (pendingPicker === result) {
                    filePlaylistName = requireNotNull(call.argument<String>("name"))
                    filePlaylistId = call.argument<String>("id")
                }
            }
            "playlistAlbumTracks" -> reply(result) { library.albums.playlistTrackIds(requireNotNull(call.argument("albumId"))) }
            "collection", "homeFeed", "pinnedPlaylists", "collectionChange", "artwork", "isFavorite",
            "playlistTargets", "playlistContains", "playlistQueueTracks", "playlistSubscriptions", "playlistFolders", "trackPlaylists", "playlistHistory", "playlistSelection",
            "listeningEvents", "deleteListeningEvent", "clearListeningEvents", "pruneListeningEvents", "listeningEventTrack",
            "listeningReport", "listeningRanking", "monthlyListeningRecap" -> reply(result) {
                library.collections.call(call)
            }
            "exportListeningEvents" -> pickDocument(result, "text/markdown", "echo-history.md") { uri ->
                library.collections.events.export(appContext.contentResolver, uri, call)
            }
            "echoLinkLocalSync" -> reply(result) {
                library.linkSync.call(
                    requireNotNull(call.argument<String>("operation")),
                    requireNotNull(call.argument<String>("payload")),
                )
            }
            "setAutoScan" -> reply(result) {
                autoScanRequested = call.argument<Boolean>("active") == true
                library.setAutoScan(autoScanRequested && activityBinding != null)
                null
            }
            "pinCollectionPlayback" -> reply(result) {
                val activity = activityBinding?.activity
                    ?: throw LibraryFailure("activityUnavailable", "The launcher is unavailable")
                shortcuts.pin(activity, requireNotNull(call.argument("kind")),
                    requireNotNull(call.argument("id")), requireNotNull(call.argument("label")))
            }
            "shareEchoImage" -> reply(result) {
                val activity = activityBinding?.activity
                    ?: throw LibraryFailure("activityUnavailable", "The share sheet is unavailable")
                shareEchoImage(activity, requireNotNull(call.argument<ByteArray>("png")))
                null
            }
            "offlineDownloads" -> reply(result) {
                withContext(Dispatchers.IO) { OfflineAudioIndex(systemAudio.context).rows() }
            }
            "playOfflineDownload" -> reply(result) {
                val uri = withContext(Dispatchers.IO) {
                    OfflineAudioIndex(systemAudio.context).uri(requireNotNull(call.argument<String>("id")))
                }
                val track = uri?.let { systemAudio.offlineTrack(it) }
                    ?: throw LibraryFailure("offlineFileMissing", "The downloaded audio file is unavailable")
                playback.playOpenedFiles(listOf(track), collection = true)
                null
            }
            "downloadOfflineCloud" -> reply(result) {
                OfflineAudioDownloads(systemAudio.context, library).download(
                    requireNotNull(call.argument<String>("source")),
                    requireNotNull(call.argument<String>("key")),
                    requireNotNull(call.argument<String>("name")),
                )
                null
            }
            "shareOriginalAudio" -> reply(result) {
                val activity = activityBinding?.activity
                    ?: throw LibraryFailure("activityUnavailable", "The share sheet is unavailable")
                val id = requireNotNull(call.argument<String>("trackId"))
                systemAudio.share(activity, id, playback.openedAudio(id))
                null
            }
            "exportLibraryBackup" -> pickDocument(result, "application/zip", "ECHO-backup.zip") { uri ->
                library.backups.export(uri, call.argument<Map<String, Any>>("settings").orEmpty())
                true
            }
            "pickEqPresets" -> pickDocument(result, "*/*", null) { uri ->
                readEqPresets(appContext, uri)
            }
            "mergeEqPresets" -> reply(result) {
                mergeEqPresets(
                    requireNotNull(call.argument("current")),
                    requireNotNull(call.argument("incoming")),
                    requireNotNull(call.argument("policy")),
                )
            }
            "exportEqPresets" -> {
                val pc = call.argument<Boolean>("pcJson") == true
                val rows = requireNotNull(call.argument<List<Map<String, Any?>>>("presets"))
                val name = if (pc) "ECHO-presets.json" else "ECHO-presets.echoeq"
                scope.launch {
                    val raw = try {
                        encodeEqExport(rows, pc)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (_: Exception) {
                        result.error("eqExport", "Unable to encode presets in this format", null)
                        return@launch
                    }
                    pickDocument(result, if (pc) "application/json" else "text/plain", name) { uri ->
                        writeEqExport(appContext, uri, raw)
                    }
                }
            }
            "pickLibraryBackup" -> pickDocument(result, "*/*", null) { uri ->
                try {
                    library.backups.prepare(uri)
                } catch (_: java.io.IOException) {
                    throw LibraryFailure("documentUnavailable", "Cannot read the backup document")
                }
            }
            "relinkBackupFolder" -> chooseFolder(result) { uri, _ ->
                library.backups.relink(requireNotNull(call.argument("session")), uri)
            }
            "restoreLibraryBackup" -> reply(result) {
                library.backups.restore(call.argument("session"), call.argument<String>("ruleAction") ?: "keep",
                    call.argument<Boolean>("replaceLabels") == true)
            }
            "discardLibraryBackup" -> reply(result) { library.backups.discard(call.argument("session")); null }
            "diagnosticCapture" -> reply(result) { MobileDiagnosticCapture.enabled(systemAudio.context) }
            "setDiagnosticCapture" -> reply(result) {
                MobileDiagnosticCapture.setEnabled(systemAudio.context, call.argument<Boolean>("enabled") == true)
            }
            "exportDiagnosticCapture" -> pickDocument(result, "application/zip", "ECHO-diagnostic-capture.zip") { uri ->
                MobileDiagnosticCapture.export(systemAudio.context, uri)
                true
            }
            "clearDiagnosticCapture" -> reply(result) { MobileDiagnosticCapture.clear(systemAudio.context); null }
            "pickM3u" -> pickDocument(result, "*/*", null) { library.files.prepareM3u(it) }
            "reviewM3u" -> reply(result) { library.files.reviewM3u(requireNotNull(call.argument<Number>("session")).toLong(), requireNotNull(call.argument("offset"))) }
            "correctM3u" -> reply(result) { library.files.correctM3u(requireNotNull(call.argument<Number>("session")).toLong(), requireNotNull(call.argument("index")), call.argument("candidate")) }
            "importM3u" -> reply(result) {
                library.files.importM3u(call.argument<Number>("session")?.toLong(), call.argument<String>("mode") ?: "new",
                    call.argument("target"), call.argument<Number>("revision")?.toLong())
            }
            "discardM3u" -> reply(result) { library.files.discardPlaylist(call.argument<Number>("session")?.toLong()); null }
            "exportM3u", "sharePlaylist" -> {
                val id = requireNotNull(call.argument<String>("id"))
                val format = app.echo.android.model.library.PlaylistExportFormat.valueOf(call.argument<String>("format") ?: "M3u")
                val name = call.argument<String>("name") ?: "Playlist.${format.extension}"
                suspend fun order() = library.collections.playlistExportOrder(id, call.argument<String>("query").orEmpty().trim().take(256),
                    call.argument("browse"), call.argument<Boolean>("inPage") == true)
                if (call.method == "sharePlaylist") {
                    val activity = activityForRequest(result) ?: return
                    reply(result) {
                        shareEchoFile(activity, name, format.mimeType, library.files.playlistBytes(id, name.substringBeforeLast('.'), format, order()))
                        true
                    }
                } else pickDocument(result, format.mimeType, name) { uri ->
                    library.files.exportPlaylist(uri, id, name.substringBeforeLast('.'), format, order())
                    true
                }
            }
            "changePlaylistCover" -> pickDocument(result, "image/*", null) { uri ->
                library.collections.savePlaylistCover(requireNotNull(call.argument<String>("id")), library.files.background(uri))
            }
            "pickTagCover" -> pickDocument(result, "image/*", null) { library.files.cover(it) }
            "pickBackgroundImage" -> pickDocument(result, "image/*", null) { library.files.background(it) }
            "openedLyrics" -> reply(result) {
                val id = requireNotNull(call.argument<String>("trackId"))
                val item = playback.activeResource(id) ?: return@reply null
                when {
                    id.startsWith(INCOMING_AUDIO_ID_PREFIX) -> systemAudio.openedLyrics(item)
                    id.startsWith("cloud:") -> MobileCloudLibrary.get(appContext).resourceLyrics(item, library.trackLyrics.sharedPriority)
                    else -> null
                }
            }
            "cueAssignment" -> reply(result) {
                val id = requireNotNull(call.argument<String>("trackId"))
                val row = library.trackForLyrics(id)
                val name = row.fileName ?: return@reply null
                if (name.endsWith(".bin", true)) return@reply null
                library.cueAssociations.find(id, name) != null
            }
            "chooseCue" -> {
                val id = requireNotNull(call.argument<String>("trackId"))
                pickDocument(result, "*/*", null) { uri ->
                    library.cueAssociations.preview(library.trackForLyrics(id), uri)
                }
            }
            "assignCue", "clearCue" -> reply(result) {
                library.assignCue(requireNotNull(call.argument<String>("trackId")),
                    if (call.method == "assignCue") requireNotNull(call.argument<String>("token")) else null)
                null
            }
            "cueChapters" -> reply(result) {
                val id = requireNotNull(call.argument<String>("trackId"))
                val item = playback.activeResource(id) ?: return@reply emptyList<Any>()
                val program = app.echo.android.model.library.CueProgram.from(item.uri)
                program.indices.mapNotNull { (index, time) ->
                    val target = time + program.beforeMs
                    if (item.durationMs > 0 && target >= item.durationMs - program.afterMs) null
                    else mapOf("index" to index, "positionMs" to target)
                }
            }
            "chooseLyricsFolder" -> chooseFolder(result, readOnly = true) { uri, flags ->
                library.updateLyricsFolder("choose", uri, flags)
            }
            "lyricsFolder" -> reply(result) {
                library.updateLyricsFolder(requireNotNull(call.argument<String>("action")))
            }
            "lyricsCalibration" -> reply(result) {
                library.trackLyrics.timingCalibration(requireNotNull(call.argument<String>("trackId")))
            }
            "setLyricsCalibration" -> reply(result) {
                val row = library.trackForLyrics(requireNotNull(call.argument<String>("trackId")))
                library.trackLyrics.setTimingCalibration(row.id, call.argument("calibration"))
                null
            }
            "lyricsSelection", "previewDiscLyrics", "saveLyricsSelection", "clearLyricsSelection", "searchTrackLyrics", "setLyricsOffset",
            "hasPreviousLyrics", "restorePreviousLyrics" -> reply(result) {
                val row = library.trackForLyrics(requireNotNull(call.argument<String>("trackId")))
                when (call.method) {
                    "lyricsSelection" -> library.trackLyrics.selection(row.id, reportReadFailure = true)
                    "hasPreviousLyrics" -> library.trackLyrics.hasPrevious(row.id)
                    "restorePreviousLyrics" -> { library.trackLyrics.restorePrevious(row.id); null }
                    "searchTrackLyrics" -> {
                        val request = row.lyricsRequest().copy(
                            title = call.argument<String>("title")?.trim()?.take(512) ?: row.title,
                            artist = call.argument<String>("artist")?.trim()?.take(512) ?: row.artist,
                        )
                        if (call.argument<Boolean>("builtInOnly") == true) library.trackLyrics.search(request) { emptyList() }
                        else library.trackLyrics.search(request, plugins::searchLyrics)
                    }
                    "previewDiscLyrics" -> library.trackLyrics.previewDisc(row,
                        requireNotNull(call.argument<String>("text")), call.argument("fileName"))
                    "saveLyricsSelection" -> {
                        library.trackLyrics.saveSelection(
                            row, requireNotNull(call.argument<String>("text")), call.argument("fileName"),
                            edited = call.argument<Boolean>("edited") == true, wholeFile = call.argument<Boolean>("wholeFile"),
                            aligned = call.argument<Boolean>("aligned") == true,
                            onlyMissing = call.argument<Boolean>("onlyMissing") == true,
                            expectedOffset = call.argument<Number>("expectedOffset")?.toLong(),
                        )
                        null
                    }
                    "clearLyricsSelection" -> { library.trackLyrics.clearSelection(row.id); null }
                    else -> {
                        library.trackLyrics.setOffset(row.id, requireNotNull(call.argument<Number>("offsetMs")).toLong())
                        null
                    }
                }
            }
            "manageLyricModels" -> {
                val action = requireNotNull(call.argument<String>("action"))
                if (action == "import") pickDocument(result, "application/zip", null) { uri ->
                    LyricAlignmentEngine.manage(appContext, action, uri)
                } else reply(result) { LyricAlignmentEngine.manage(appContext, action) }
            }
            "compareLyricTimings" -> reply(result) {
                val id = requireNotNull(call.argument<String>("trackId"))
                val row = if (id.startsWith(INCOMING_AUDIO_ID_PREFIX)) {
                    // Only a currently playing, previously granted file. No arbitrary URI from Flutter.
                    val item = playback.openedAudio(id) ?: throw LibraryFailure("trackMissing", "Playback changed")
                    val uri = Uri.parse(item.uri)
                    require(uri.scheme == "content" || uri.scheme == "file")
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        val size = appContext.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1L
                        val modified = if (uri.scheme == "file") java.io.File(requireNotNull(uri.path)).lastModified()
                            else android.provider.DocumentsContract.isDocumentUri(appContext, uri).takeIf { it }?.let {
                                runCatching { android.provider.DocumentsContract.Document.COLUMN_LAST_MODIFIED.let { column ->
                                    appContext.contentResolver.query(uri, arrayOf(column), null, null, null)
                                        ?.use { if (it.moveToFirst()) it.getLong(0) else null }
                                } }.getOrNull()
                            }
                        app.echo.android.data.LibraryTrackEntity(id, item.uri, item.title, item.artist, item.album,
                            item.albumArtist, null, item.durationMs, item.trackNumber, item.discNumber, null, null, size,
                            dateModifiedSeconds = modified?.takeIf { it > 0L }?.div(1000) ?: -1L, source = "incoming")
                    }
                } else library.trackForLyrics(id)
                LyricAlignmentEngine.compare(appContext, row,
                    requireNotNull(call.argument<List<List<Map<String, Any?>>>>("candidates")),
                    requireNotNull(call.argument<String>("requestId")), false, call.argument<Boolean>("background") == true,
                ).map { it.toChannel() }
            }
            "exportTrackLyrics" -> {
                val fileName = call.argument<String>("fileName").orEmpty()
                val text = call.argument<String>("text").orEmpty()
                val mime = when (fileName.substringAfterLast('.')) {
                    "ttml" -> "application/ttml+xml"
                    "json" -> "application/json"
                    else -> "text/plain"
                }
                pickDocument(result, mime, fileName) { uri ->
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        val bytes = text.toByteArray()
                        require(bytes.size in 1..4 * 1024 * 1024)
                        requireNotNull(appContext.contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                        true
                    }
                }
            }
            "lyricAlignmentStatus" -> reply(result) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    LyricAlignmentModels.status(appContext)
                }
            }
            "alignLyrics" -> reply(result) {
                val row = library.trackForLyrics(requireNotNull(call.argument<String>("trackId")))
                LyricAlignmentEngine.generate(appContext, row,
                    requireNotNull(call.argument<List<Map<String, Any?>>>("lines")),
                    requireNotNull(call.argument<String>("requestId")), call.argument<Boolean>("download") == true)
            }
            "cancelLyricAlignment" -> {
                call.argument<String>("requestId")?.let(LyricAlignmentEngine::cancel)
                result.success(null)
            }
            "onlineTrackLyrics" -> reply(result) {
                library.trackLyrics.online(
                    library.trackForLyrics(requireNotNull(call.argument<String>("trackId"))),
                    allowNetwork = call.argument<Boolean>("allowNetwork") != false,
                )
            }
            "onlineLyricsForMetadata" -> reply(result) {
                library.trackLyrics.onlineForMetadata(EchoLyricsSearchRequest(
                    requireNotNull(call.argument<String>("title")).take(512),
                    requireNotNull(call.argument<String>("artist")).take(512),
                    call.argument<String>("album")?.take(512),
                    call.argument<Number>("durationMs")?.toLong()?.coerceAtLeast(0) ?: 0,
                ))
            }
            "setSharedLyricsPriority" -> reply(result) {
                val priority = requireNotNull(call.argument<String>("priority"))
                require(priority == "embedded" || priority == "file" || priority == "online")
                if (library.trackLyrics.sharedPriority != priority) {
                    library.trackLyrics.sharedPriority = priority
                    library.lyricSearch.rebuild(force = true)
                }
                null
            }
            "searchHistory" -> reply(result) {
                val record = call.argument<String>("record")
                val remove = call.argument<String>("remove")
                when {
                    call.argument<Boolean>("clear") == true -> searchHistory.clear()
                    remove != null -> searchHistory.remove(remove)
                    record != null -> searchHistory.record(record)
                }
                searchHistory.queries.first()
            }
            "cancelSearchWindow" -> {
                searchWindows[call.argument<Int>("id")]?.cancel()
                result.success(null)
            }
            "awaitLyricIndex" -> reply(result) { library.lyricSearch.awaitIndex(); null }
            "searchTrackWindow", "searchAlbumWindow", "searchLyricWindow" -> reply(result, searchId = call.argument<Int>("id")) {
                val query = call.argument<String>("query").orEmpty().trim()
                val offset = requireNotNull(call.argument<Int>("offset"))
                val limit = requireNotNull(call.argument<Int>("limit"))
                require(query.isNotEmpty() && query.length <= 256 && offset in 0..Int.MAX_VALUE - 200 && limit in 1..200)
                when (call.method) {
                    "searchTrackWindow" -> library.searchTracks(query, offset, limit)
                    "searchLyricWindow" -> library.lyricSearch.search(query, offset, limit)
                    else -> library.albums.albums(query, null, offset, limit, "album", false, null, exactTotal = false)
                }
            }
            "trackIndex" -> reply(result) {
                val query = call.argument<String>("query").orEmpty().trim()
                val trackId = requireNotNull(call.argument<String>("trackId"))
                require(query.length <= 256 && trackId.isNotEmpty())
                val options = localBrowseOptions(requireNotNull(call.argument<Map<String, Any?>>("browse")))
                library.trackIndex(trackId, query, options)
            }
            "albums" -> reply(result) {
                val query = call.argument<String>("query").orEmpty().trim()
                val offset = call.argument<Int>("offset") ?: 0
                val limit = call.argument<Int>("limit") ?: 60
                require(query.length <= 256 && offset >= 0 && limit in 1..200)
                library.albums.albums(query, call.argument<String>("albumArtist"), offset, limit,
                    call.argument<String>("sort") ?: "album", call.argument<Boolean>("descending") == true,
                    call.argument<Map<String, Any?>>("browse")?.let { localBrowseOptions(it + ("sort" to "Title")).filter })
            }
            "isAlbumFavorite" -> reply(result) {
                library.albums.isFavorite(requireNotNull(call.argument<String>("albumId")))
            }
            "setAlbumFavorite" -> reply(result) {
                library.albums.setFavorite(requireNotNull(call.argument<String>("albumId")), requireNotNull(call.argument<Boolean>("favorite")))
                null
            }
            "albumTrackPage" -> reply(result) {
                library.albums.trackPage(requireNotNull(call.argument("albumId")),
                    requireNotNull(call.argument("offset")), requireNotNull(call.argument("limit")))
            }
            "albumTracks" -> reply(result) { library.albums.tracks(requireNotNull(call.argument<String>("albumId"))) }
            "chooseFolder" -> chooseFolder(result) { uri, flags -> library.registerFolder(uri, flags) }
            "selectFolder" -> chooseFolder(result) { uri, flags -> library.selectFolder(uri, flags, call.argument("expected")) }
            "chooseExcludedPath" -> chooseFolder(result) { uri, _ -> library.excludedPath(uri) }
            "discoverInFolder" -> chooseFolder(result) { uri, _ -> library.discovered.discover(uri.toString()) }
            "discoverPlaylists" -> reply(result) { library.discovered.discover(null) }
            "importDiscovered" -> reply(result) { library.discovered.import(requireNotNull(call.argument("id"))); null }
            "lastManualScan" -> reply(result) { library.lastManualResult?.toChannel() }
            "readScanRules" -> reply(result) { library.readScanRules() }
            "librarySummary" -> reply(result) { library.summary.read() }
            "migrateScanDuration" -> reply(result) { library.migrateScanDuration(requireNotNull(call.argument<Number>("ms")).toLong()); null }
            "saveScanRules" -> reply(result) { library.saveScanRules(requireNotNull(call.argument("rules"))); null }
            "confirmFolder" -> reply(result) { library.confirmFolder(requireNotNull(call.argument("token")),
                folderRules(requireNotNull(call.argument("rules")))) }
            "updateFolderRules" -> reply(result) { library.updateFolderRules(requireNotNull(call.argument("id")),
                folderRules(requireNotNull(call.argument("rules")))); null }
            "loadLyricsFont" -> reply(result) { library.lyricFont.load() }
            "importLyricsFont" -> pickDocument(result, "*/*", null) { library.lyricFont.pick(it) }
            "resetLyricsFont" -> reply(result) { library.lyricFont.reset(); null }
            "chooseLyricsFile" -> launchPicker(result, LYRICS_PICKER_REQUEST, Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            "appPermissions" -> reply(result) {
                val context = activityBinding?.activity
                    ?: throw LibraryFailure("activityUnavailable", "Application permissions are unavailable")
                mapOf(
                    "audio" to library.hasAudioAccess(),
                    "notifications" to context.getSystemService(NotificationManager::class.java).areNotificationsEnabled(),
                )
            }
            "openAppPermissions" -> reply(result) {
                val activity = activityBinding?.activity
                    ?: throw LibraryFailure("activityUnavailable", "Application settings are unavailable")
                activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", activity.packageName, null)))
                null
            }
            "requestAudioAccess" -> requestAudioAccess(result)
            "audioNeedsSettingsAfterDenial" -> result.success(audioNeedsSettingsAfterDenial)
            "requestNotifications" -> requestNotifications(result)
            "hasLocalNetworkAccess" -> {
                val origin = call.argument<String>("origin")
                result.success(appContext.hasEchoLocalNetworkAccess() ||
                    (origin != null && !echoAddressNeedsLocalNetworkAccess(origin)))
            }
            "requestLocalNetwork" -> {
                if (appContext.hasEchoLocalNetworkAccess()) {
                    result.success(true)
                } else {
                    val activity = activityForRequest(result) ?: return
                    requestAppPermission(activity, Manifest.permission.ACCESS_LOCAL_NETWORK, result)
                }
            }
            "readTrackDetails" -> reply(result) {
                library.readTrackDetails(requireNotNull(call.argument<String>("trackId")))
            }
            "readTrackTags" -> reply(result) { library.readTrackTags(requireNotNull(call.argument<String>("trackId"))) }
            "inspectLibraryTrack" -> reply(result) {
                val row = library.trackForLyrics(requireNotNull(call.argument<String>("trackId")))
                library.care.inspect(row, call.argument<Boolean>("preview") == true)
            }
            "applyLibraryCare" -> reply(result) {
                val id = requireNotNull(call.argument<String>("trackId"))
                val patch = requireNotNull(call.argument<Map<String, Any?>>("patch"))
                val saved = library.applyCare(id, requireNotNull(call.argument("revision")), patch)
                if (saved && patch["lyrics"] == null) {
                    // A track may disappear after commit. Do not ask the UI to repeat a completed write.
                    runCatching { EchoPlaybackProcessRuntime.updateTrackTags(library.trackForLyrics(id).toEchoTrack()) }
                }
                saved
            }
            "saveTrackTags" -> reply(result) {
                saveTrackTags(requireNotNull(call.argument<String>("trackId")), requireNotNull(call.argument("patch")))
                null
            }
            "analyzeTrackReplayGain" -> reply(result) { analyzeTrackReplayGain(requireNotNull(call.argument("trackId"))) }
            "analyzeAlbumReplayGain" -> reply(result) {
                val request = requireNotNull(call.argument<String>("requestId"))
                require(request.length in 1..100 && request !in albumGainRequests)
                albumGainRequests[request] = checkNotNull(currentCoroutineContext()[Job])
                try {
                    library.analyzeAlbumReplayGain(requireNotNull(call.argument("trackIds")))
                } catch (_: CancellationException) {
                    throw LibraryFailure("albumGainCancelled", "Album analysis was cancelled")
                } finally {
                    albumGainRequests.remove(request)
                }
            }
            "cancelAlbumReplayGain" -> {
                albumGainRequests[call.argument<String>("requestId")]?.cancel()
                result.success(null)
            }
            "readTrackLyrics" -> reply(result) {
                library.trackLyrics.sources(library.trackForLyrics(requireNotNull(call.argument<String>("trackId"))))
            }
            "readLyricsFile" -> reply(result) {
                val row = library.trackForLyrics(requireNotNull(call.argument<String>("trackId")))
                library.trackLyrics.readSidecar(row, requireNotNull(call.argument<String>("path")))
            }
            "previewLyrics" -> reply(result) {
                library.trackLyrics.preview(requireNotNull(call.argument<String>("text")), call.argument("fileName"))
            }
            "hasAudioAccess", "folders", "forgetFolder", "scanLibrary", "startScan", "cancelScan", "latestScan", "tracks" -> reply(
                result, searchId = if (call.method == "tracks") call.argument<Int>("id") else null,
            ) {
                when (call.method) {
                    "hasAudioAccess" -> library.hasAudioAccess()
                    "folders" -> library.folders()
                    "forgetFolder" -> {
                        library.forgetFolder(requireNotNull(call.argument<String>("folderId")))
                        null
                    }
                    "scanLibrary" -> library.scanLibrary().toChannel()
                    "startScan" -> {
                        val folderId = call.argument<String>("folderId")
                        val forceMetadataRead = call.argument<Boolean>("forceMetadataRead") ?: false
                        require(folderId != null || !forceMetadataRead)
                        library.startScan(folderId, forceMetadataRead).toChannel()
                    }
                    "cancelScan" -> library.cancelScan(requireNotNull(call.argument<String>("scanId")))
                    "latestScan" -> library.progress.value.toChannel()
                    else -> {
                        val query = call.argument<String>("query").orEmpty().trim()
                        val offset = call.argument<Int>("offset") ?: 0
                        val limit = call.argument<Int>("limit") ?: 50
                        require(query.length <= 256 && offset >= 0 && limit in 1..200)
                        library.tracks(query, offset, limit,
                            call.argument<Map<String, Any?>>("browse")?.let(::localBrowseOptions),
                            knownCount = call.argument<Int>("knownCount"))
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        onCancel(null)
        subscription = scope.launch { library.progress.collect { sink.success(it.toChannel()) } }
    }

    override fun onCancel(arguments: Any?) {
        subscription?.cancel()
        subscription = null
    }

    private fun requestAudioAccess(result: MethodChannel.Result) {
        audioNeedsSettingsAfterDenial = null
        if (library.hasAudioAccess()) {
            result.success(true)
            return
        }
        val activity = activityForRequest(result) ?: return
        requestAppPermission(activity, library.audioPermission, result)
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        val activity = activityForRequest(result) ?: return
        if (activity.getSystemService(NotificationManager::class.java).areNotificationsEnabled()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            requestAppPermission(activity, Manifest.permission.POST_NOTIFICATIONS, result)
            return
        }
        reply(result) {
            activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName))
            null
        }
    }

    private fun requestAppPermission(activity: Activity, permission: String, result: MethodChannel.Result) {
        pendingPermission = result
        try {
            activity.requestPermissions(arrayOf(permission), APP_PERMISSION_REQUEST)
        } catch (_: IllegalStateException) {
            pendingPermission = null
            result.error("activityUnavailable", "The permission request could not be opened", null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode == TAG_STORAGE_REQUEST) {
            val consent = pendingTagConsent ?: return false
            consent.complete(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            return true
        }
        if (requestCode != APP_PERMISSION_REQUEST) return false
        val result = pendingPermission ?: return false
        pendingPermission = null
        // Before the first request and on a cancelled dialog, false does not
        // imply that Android will suppress the next permission prompt.
        if (permissions.firstOrNull() == library.audioPermission &&
            grantResults.firstOrNull() == PackageManager.PERMISSION_DENIED
        ) {
            audioNeedsSettingsAfterDenial = activityBinding?.activity
                ?.shouldShowRequestPermissionRationale(library.audioPermission)?.not()
        }
        result.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        return true
    }

    private fun chooseFolder(result: MethodChannel.Result, readOnly: Boolean = false, action: suspend (Uri, Int) -> Any?) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or (if (readOnly) 0 else Intent.FLAG_GRANT_WRITE_URI_PERMISSION) or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        launchPicker(result, FOLDER_REQUEST, intent)
        if (pendingPicker === result) folderAction = action
    }

    private fun pickDocument(result: MethodChannel.Result, mime: String, name: String?, action: suspend (Uri) -> Any?) {
        if (pendingPicker != null) {
            result.error("requestBusy", "A picker is already open", null)
            return
        }
        val intent = Intent(if (name == null) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            if (name != null) putExtra(Intent.EXTRA_TITLE, name)
        }
        launchPicker(result, LIBRARY_DOCUMENT_REQUEST, intent)
        if (pendingPicker === result) documentAction = action
    }

    @Suppress("DEPRECATION")
    private fun launchPicker(result: MethodChannel.Result, requestCode: Int, intent: Intent) {
        val activity = activityForRequest(result) ?: return
        pendingPicker = result
        try {
            activity.startActivityForResult(intent, requestCode)
        } catch (_: ActivityNotFoundException) {
            pendingPicker = null
            result.error("pickerUnavailable", "The system picker is unavailable", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (plugins.onActivityResult(requestCode, resultCode, data)) return true
        if (cloud.onActivityResult(requestCode, resultCode, data)) return true
        if (requestCode == TAG_MEDIA_REQUEST) {
            val consent = pendingTagConsent ?: return false
            consent.complete(resultCode == Activity.RESULT_OK)
            return true
        }
        if (requestCode == FILE_TREE || requestCode == FILE_DOCUMENTS) {
            val result = pendingPicker ?: return false
            pendingPicker = null
            val name = filePlaylistName
            val id = filePlaylistId
            filePlaylistName = null
            filePlaylistId = null
            if (data == null || resultCode != Activity.RESULT_OK) result.success(null)
            else reply(result) {
                val clip = data.clipData
                val uris = if (clip != null) {
                    require(clip.itemCount <= app.echo.android.data.FilePlaylistStore.MaxEntries)
                    List(clip.itemCount) { requireNotNull(clip.getItemAt(it).uri) }
                } else listOf(requireNotNull(data.data))
                library.tools.saveFilePlaylist(requireNotNull(name), uris, requestCode == FILE_TREE, id)
            }
            return true
        }
        if (requestCode !in setOf(FOLDER_REQUEST, LYRICS_PICKER_REQUEST, LIBRARY_DOCUMENT_REQUEST)) return false
        val result = pendingPicker ?: return false
        pendingPicker = null
        val folder = folderAction
        folderAction = null
        val document = documentAction
        documentAction = null
        val uri = data?.data ?: data?.clipData?.takeIf { it.itemCount == 1 }?.getItemAt(0)?.uri
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        if (requestCode == LIBRARY_DOCUMENT_REQUEST) reply(result) { checkNotNull(document)(uri) }
        else if (requestCode == LYRICS_PICKER_REQUEST) reply(result) { library.trackLyrics.readPicked(uri) }
        else reply(result, permissionError = "folderPermission") { checkNotNull(folder)(uri, data?.flags ?: 0) }
        return true
    }

    private suspend fun saveTrackTags(trackId: String, patch: Map<String, Any?>) {
        var saved = library.saveTrackTags(trackId, patch)
        val first = saved.fileWrite
        if (first is EmbeddedTagWriteResult.NeedsMediaStoreConsent || first == EmbeddedTagWriteResult.NeedsStoragePermission) {
            if (!requestTagConsent(first)) throw LibraryFailure("permissionDenied", "Write access was declined")
            saved = library.saveTrackTags(trackId, patch)
        }
        if (saved.indexUpdated && saved.fileWrite == EmbeddedTagWriteResult.NotLocal &&
            app.echo.android.model.library.CueSheetPolicy.isCueTrackId(trackId)) {
            EchoPlaybackProcessRuntime.updateTrackTags(library.trackForLyrics(trackId).toEchoTrack())
            return
        }
        when (saved.fileWrite) {
            is EmbeddedTagWriteResult.Written -> {
                if (patch.editsReplayGain()) {
                    EchoPlaybackProcessRuntime.enginePolicyOrNull()?.invalidateReplayGain(trackId)
                }
                if (!saved.indexUpdated) throw LibraryFailure("indexUpdateFailed", "Tags were written but the catalog entry changed")
                try {
                    EchoPlaybackProcessRuntime.updateTrackTags(library.trackForLyrics(trackId).toEchoTrack())
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    Log.w("EchoLibraryPlugin", "Tags were saved but the active queue could not be refreshed", error)
                }
            }
            EmbeddedTagWriteResult.NotLocal -> throw LibraryFailure("notEditable", "Tag editing requires a whole local audio file")
            EmbeddedTagWriteResult.UnsupportedFormat -> throw LibraryFailure("unsupportedFormat", "This audio format cannot be written")
            EmbeddedTagWriteResult.NeedsStoragePermission, is EmbeddedTagWriteResult.NeedsMediaStoreConsent ->
                throw LibraryFailure("permissionDenied", "Write access is still unavailable")
            EmbeddedTagWriteResult.SourceChanged -> throw LibraryFailure("tagSourceChanged", "The audio file changed during tag editing")
            EmbeddedTagWriteResult.RecoveryRequired -> throw LibraryFailure("tagRecoveryRequired", "The original audio was kept for recovery")
            EmbeddedTagWriteResult.Failed -> throw LibraryFailure("writeFailed", "The audio tags could not be saved")
        }
    }

    @UnstableApi
    private suspend fun analyzeTrackReplayGain(trackId: String): Float {
        val measurement = library.analyzeReplayGain(trackId)
        val gain = measurement.gainDb()
        val first = library.writeReplayGain(trackId, gain, measurement.opus)
        val written = if (first is EmbeddedTagWriteResult.NeedsMediaStoreConsent || first == EmbeddedTagWriteResult.NeedsStoragePermission) {
            if (!requestTagConsent(first)) throw LibraryFailure("permissionDenied", "Write access was declined")
            library.writeReplayGain(trackId, gain, measurement.opus)
        } else first
        when (written) {
            is EmbeddedTagWriteResult.Written -> EchoPlaybackProcessRuntime.enginePolicyOrNull()?.invalidateReplayGain(trackId)
            EmbeddedTagWriteResult.NotLocal -> throw LibraryFailure("replayGainNotLocal", "This requires a whole local audio file")
            EmbeddedTagWriteResult.UnsupportedFormat -> throw LibraryFailure("unsupportedFormat", "This audio format cannot be written")
            EmbeddedTagWriteResult.NeedsStoragePermission, is EmbeddedTagWriteResult.NeedsMediaStoreConsent ->
                throw LibraryFailure("permissionDenied", "Write access is still unavailable")
            EmbeddedTagWriteResult.SourceChanged -> throw LibraryFailure("tagSourceChanged", "The audio file changed during ReplayGain analysis")
            EmbeddedTagWriteResult.RecoveryRequired -> throw LibraryFailure("tagRecoveryRequired", "The original audio was kept for recovery")
            EmbeddedTagWriteResult.Failed -> throw LibraryFailure("writeFailed", "The ReplayGain tag could not be saved")
        }
        return gain
    }

    @Suppress("DEPRECATION")
    private suspend fun requestTagConsent(write: EmbeddedTagWriteResult): Boolean {
        val activity = activityBinding?.activity
        activityRequestError(activity)?.let { throw LibraryFailure(it, "The system write request could not be opened") }
        checkNotNull(activity)
        val consent = CompletableDeferred<Boolean>()
        pendingTagConsent = consent
        try {
            if (write == EmbeddedTagWriteResult.NeedsStoragePermission) {
                activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), TAG_STORAGE_REQUEST)
            } else {
                val media = write as EmbeddedTagWriteResult.NeedsMediaStoreConsent
                val sender = media.intentSender ?: if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    MediaStore.createWriteRequest(activity.contentResolver, listOf(Uri.parse(media.uriString))).intentSender
                } else {
                    throw LibraryFailure("permissionUnavailable", "Android could not request access to this file")
                }
                activity.startIntentSenderForResult(sender, TAG_MEDIA_REQUEST, null, 0, 0, 0)
            }
            return consent.await()
        } catch (_: IntentSender.SendIntentException) {
            throw LibraryFailure("permissionUnavailable", "Android could not open the write request")
        } catch (_: IllegalArgumentException) {
            throw LibraryFailure("permissionUnavailable", "Android could not request access to this file")
        } finally {
            pendingTagConsent = null
        }
    }

    private fun activityRequestError(activity: Activity?): String? = when {
        activity == null || activity.isFinishing -> "activityUnavailable"
        pendingPicker != null || pendingPermission != null || pendingTagConsent != null -> "requestBusy"
        else -> null
    }

    private fun activityForRequest(result: MethodChannel.Result): Activity? {
        val activity = activityBinding?.activity
        val error = activityRequestError(activity) ?: return activity
        result.error(error, "The system request could not be opened", null)
        return null
    }

    private fun reply(
        result: MethodChannel.Result,
        permissionError: String = "permissionDenied",
        searchId: Int? = null,
        block: suspend () -> Any?,
    ) {
        val job = scope.launch(start = if (searchId == null) CoroutineStart.DEFAULT else CoroutineStart.LAZY) {
            try {
                result.success(block())
            } catch (cancelled: CancellationException) {
                if (searchId != null) result.success(null)
                throw cancelled
            } catch (error: LibraryFailure) {
                result.error(error.code, error.message, null)
            } catch (_: SecurityException) {
                result.error(permissionError, "Media access is required", null)
            } catch (_: IllegalArgumentException) {
                result.error("invalidArguments", "Invalid library request", null)
            } catch (_: Exception) {
                result.error("libraryFailed", "The library request failed", null)
            } finally {
                if (searchId != null) searchWindows.remove(searchId)
            }
        }
        if (searchId != null) {
            searchWindows[searchId] = job
            job.start()
        }
    }

    private companion object {
        const val FILE_DOCUMENTS = 41333
        const val FILE_TREE = 41334
        const val FOLDER_REQUEST = 41327
        const val APP_PERMISSION_REQUEST = 41328
        const val TAG_MEDIA_REQUEST = 41329
        const val TAG_STORAGE_REQUEST = 41330
        const val LYRICS_PICKER_REQUEST = 41331
        const val LIBRARY_DOCUMENT_REQUEST = 41332
    }
}
