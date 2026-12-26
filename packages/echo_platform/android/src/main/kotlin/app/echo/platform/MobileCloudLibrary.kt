package app.echo.platform

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import app.echo.android.data.EchoSecretStore
import app.echo.android.data.OneDriveLibrary
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal class MobileCloudLibrary private constructor(context: Context) {
    private val resolver = context.contentResolver
    private val cueFiles = CloudCueFiles(context.applicationContext, this)
    private val catalogs = java.util.concurrent.ConcurrentHashMap<String, CloudMediaCatalog>()
    private val offline = NavidromeOffline(context)
    private val favoriteDownloads = NavidromeFavoriteDownloads(context)
    private val index = CloudCatalogIndex(context)
    private val secrets = EchoSecretStore(context)
    private val flight = Mutex()
    private val edit = Mutex()
    private val google = CloudGoogleDrive(context)
    private val oneDrive = OneDriveLibrary(context, oneDriveClientId(context), secretKey = "mobile_onedrive_connection")
    private val reports = NavidromeReports(context) { resource, time ->
        val saved = source(resource.source)
        if (!saved.scrobble) throw NavidromeDeliveryFailure("dismissed")
        saved.navidrome().submitListen(resource.key, time)
    }

    suspend fun sources(): Map<String, Any?> {
        oneDrive.load()
        val entries = connections().map { it.describe() } + listOfNotNull(oneDrive.connectedSourceId?.let {
            mapOf("id" to it, "kind" to "oneDrive", "name" to "OneDrive")
        })
        return mapOf(
            "entries" to entries,
            "oneDrive" to oneDrive.isAvailable,
            "googleDrive" to google.available,
        )
    }

    suspend fun webDav(kind: String, address: String, username: String, password: String, save: Boolean) {
        require(kind == "webDav" || kind == "alist")
        val user = username.trim()
        require(user.length <= 512 && ':' !in user && password.length <= 4096 && (user.isNotEmpty() || password.isEmpty()))
        val root = CloudWebDav.root(address, kind == "alist")
        CloudWebDav(root, user, password).browse(null, null)
        if (!save) return
        edit.withLock {
            val current = connections()
            val existing = current.firstOrNull { it.kind in setOf("webDav", "alist") && it.endpoint == root.toString() && it.user == user }
            val connection = CloudConnection(existing?.id ?: newId(), kind, root.toString(), user, password)
            replace(current.filterNot { it.id == connection.id } + connection)
        }
    }

    suspend fun saveNavidrome(address: String, username: String, password: String, save: Boolean, apiKey: Boolean = false) {
        val suppliedUser = username.trim()
        val secret = if (apiKey) password.trim() else password
        require(suppliedUser.length <= 512 && (apiKey || suppliedUser.isNotEmpty()) && secret.length in 1..4096)
        val (origin, user) = MobileNavidrome.signIn(address, suppliedUser, secret, apiKey)
        if (!save) return
        edit.withLock {
            val current = connections()
            val matches = current.filter { it.kind == "navidrome" && it.endpoint == origin.toString() }
            val previous = matches.firstOrNull { it.user == user }
                ?: matches.singleOrNull { apiKey && it.user.equals(user, ignoreCase = true) }
            val connection = CloudConnection(
                previous?.id ?: (MobileNavidrome.prefix + newId()), "navidrome", origin.toString(), user,
                secret,
                previous?.bitRate ?: 0, previous?.scrobble ?: true, apiKey,
            )
            replace(current.filterNot { it.id == connection.id } + connection)
        }
    }

    suspend fun navidromeSettings(id: String, bitRate: Int, scrobble: Boolean) {
        require(bitRate in MobileNavidrome.bitRates)
        edit.withLock {
            val current = connections()
            if (current.none { it.id == id && it.kind == "navidrome" }) throw CloudFailure("sourceMissing")
            replace(current.map { if (it.id == id) it.withPlayback(bitRate, scrobble) else it })
        }
    }

    fun navidrome(id: String): MobileNavidrome = source(id).navidrome()

    // Keep one bounded server snapshot so native pagination cannot splice in a different queue.
    @Volatile private var lastQueue: Pair<String, Map<String, Any?>>? = null

    suspend fun readAccount(id: String, view: String, offset: Int): Map<String, Any?> {
        val result = navidrome(id).account(id, view, offset)
        if (view == "queue") lastQueue = if ((result["entries"] as List<*>).size > MobileNavidrome.playbackQueueLimit)
            id to result else null
        return result
    }

    fun queueSnapshot(id: String, revision: String?): Map<String, Any?>? =
        lastQueue?.takeIf { it.first == id && revision != null && it.second["revision"] == revision }?.second

    fun offlineMedia(uri: Uri): Uri? {
        if (uri.scheme != "echo-cloud" || uri.query != null || uri.fragment != null) return null
        val (source, key) = uri.pathSegments.takeIf { it.size == 2 } ?: return null
        return when (uri.authority) {
            "artwork" -> offline.artwork(source, key)?.let(Uri::fromFile)
            "track" -> NavidromeMedia.from(uri.toString())?.let(offline::audio)
            else -> null
        }
    }

    fun offlinePage(source: String, offset: Int, token: String?, limit: Int, query: String): Map<String, Any?> =
        offline.page(source, navidrome(source), offset, token, limit, query)

    suspend fun offlinePolicy(source: String, wifiOnly: Boolean?, favorites: Boolean?): Map<String, Boolean> = edit.withLock {
        navidrome(source)
        if (wifiOnly != null && favorites != null) favoriteDownloads.set(source, wifiOnly, favorites)
        favoriteDownloads.settings(source)
    }

    fun scheduleOfflineFavorites(source: String) = favoriteDownloads.scheduleNow(source)

    suspend fun syncOfflineFavorites(): Boolean {
        var retry = false
        for (source in connections().filter { it.kind == "navidrome" && favoriteDownloads.enabled(it.id) }) {
            try {
                offline.downloadGroup(source.id, "favorites", NavidromeFavoriteDownloads.key, "Favorites",
                    checkNetwork = { favoriteDownloads.requireNetwork(source.id, automatic = true) },
                ) { navidrome(source.id) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                if (failure !is CloudFailure || failure.code in setOf("network", "cloudUnavailable", "serverError", "rateLimited", "navidromeOfflineWifiRequired")) {
                    retry = true
                }
            }
        }
        return retry
    }

    fun offlineLocation(source: String): String? {
        navidrome(source)
        return offline.location(source)
    }

    suspend fun setOfflineLocation(source: String, tree: Uri?) = edit.withLock {
        navidrome(source)
        offline.setDirectory(source, tree)
    }

    suspend fun offlineGroup(source: String, command: String, key: String, kind: String?, title: String?): Any? {
        navidrome(source)
        return when (command) {
            "download" -> {
                require(kind != "favorites" || key == NavidromeFavoriteDownloads.key)
                offline.downloadGroup(source, requireNotNull(kind), key, requireNotNull(title),
                    checkNetwork = { favoriteDownloads.requireNetwork(source) },
                ) { navidrome(source) }
            }
            "remove" -> {
                if (key == NavidromeOfflineGroups.token(source, "favorites", NavidromeFavoriteDownloads.key)) {
                    favoriteDownloads.disable(source)
                }
                offline.removeGroup(source, key)
                null
            }
            else -> throw IllegalArgumentException()
        }
    }

    suspend fun navidromeLyrics(source: String, key: String, artist: String, title: String): Map<String, Any?> {
        val client = navidrome(source)
        return offline.lyrics(NavidromeMedia(source, key)) ?: client.lyrics(key, artist, title)
    }

    suspend fun setOffline(source: String, key: String, download: Boolean) {
        val resource = NavidromeMedia(source, key)
        if (download) {
            offline.download(resource, checkNetwork = { favoriteDownloads.requireNetwork(source) }) { navidrome(source) }
        } else offline.remove(resource)
    }

    fun startReports() = reports.start()

    fun reportPage(source: String, offset: Int): Map<String, Any?> {
        navidrome(source)
        return reports.page(source, offset)
    }

    fun resolveReport(source: String, key: String, retry: Boolean) {
        navidrome(source)
        reports.resolve(source, requireNotNull(key.toLongOrNull()), retry)
    }

    suspend fun reportNavidrome(resource: NavidromeMedia, submitted: Boolean, title: String, startedAt: Long) {
        val saved = source(resource.source)
        if (!saved.scrobble) return
        if (submitted) reports.enqueue(resource, title, startedAt)
        else saved.navidrome().scrobble(resource.key, false, startedAt)
    }

    suspend fun saveSmb(address: String, username: String, password: String, save: Boolean) {
        val smb = CloudSmb(address, username.trim(), password)
        smb.browse(null, null)
        if (save) {
            edit.withLock {
                val current = connections()
                val existing = current.firstOrNull { it.kind == "smb" && it.endpoint == smb.normalized && it.user == username.trim() }
                val entry = CloudConnection(existing?.id ?: "smb-" + newId(), "smb", smb.normalized, username.trim(), password)
                replace(current.filterNot { it.id == entry.id } + entry)
            }
        }
    }

    suspend fun saveTree(uri: Uri) {
        val tree = CloudDocumentTree(resolver, uri)
        tree.browse(null, null)
        edit.withLock {
            val current = connections()
            if (current.none { it.kind == "sshfs" && it.endpoint == uri.toString() }) {
                replace(current + CloudConnection("sshfs-" + newId(), "sshfs", uri.toString()))
            }
        }
    }

    fun smbFile(uri: Uri): SharedSmbFile? {
        val parts = uri.pathSegments
        if (parts.size != 2 || !parts[0].startsWith("smb-")) return null
        val saved = source(parts[0])
        require(saved.kind == "smb")
        return saved.smb().open(parts[1])
    }

    fun mountedUri(uri: Uri): Uri? {
        val parts = uri.pathSegments
        if (parts.size != 2 || !parts[0].startsWith("sshfs-")) return null
        val saved = source(parts[0])
        require(saved.kind == "sshfs")
        return CloudDocumentTree(resolver, Uri.parse(saved.endpoint)).document(parts[1])
    }

    suspend fun saveMedia(kind: String, address: String, username: String, secret: String, save: Boolean) {
        require(kind in CloudMediaCatalog.kinds)
        val user = username.trim()
        require((kind != "fnMusic" || user.isNotEmpty()) && secret.length in 1..4096)
        val base = CloudMediaCatalog.origin(address, kind)
        val previous = connections().firstOrNull { it.kind == kind && it.endpoint == base.toString() && it.user == user }
        val candidate = CloudConnection(previous?.id ?: "$kind-" + newId(), kind, base.toString(), user, secret)
        candidate.media().browse(null, null)
        if (!save) return
        edit.withLock {
            val current = connections()
            val existing = current.firstOrNull { it.kind == kind && it.endpoint == base.toString() && it.user == user }
            val replacement = if (existing == null || existing.id == candidate.id) candidate else
                CloudConnection(existing.id, kind, base.toString(), user, secret)
            replace(current.filterNot { it.id == replacement.id } + replacement)
            catalogs.remove(replacement.id)
        }
    }

    suspend fun artwork(source: String, key: String, size: Int): ByteArray? {
        val connection = source(source)
        return when (connection.kind) {
            "navidrome" -> if (offline.isArtworkKey(key)) offline.artwork(source, key)?.readBytes()
                else connection.navidrome().artwork(key, size)
            in CloudMediaCatalog.kinds -> media(connection).artwork(key, size)
            else -> null
        }
    }

    private fun media(connection: CloudConnection): CloudMediaCatalog =
        catalogs.computeIfAbsent(connection.id) { connection.media() }

    suspend fun connect(kind: String, open: suspend (String) -> Unit, approve: suspend (PendingIntent) -> Intent) {
        if (!flight.tryLock()) throw CloudFailure("authorizationBusy")
        try {
            when (kind) {
                "oneDrive" -> {
                    if (!oneDrive.isAvailable) throw CloudFailure("oneDriveUnavailable")
                    oneDrive.connect(open)
                }
                "googleDrive" -> {
                    if (connections().any { it.kind == kind }) throw CloudFailure("removeExistingAccount")
                    val account = google.connect(approve)
                    edit.withLock { replace(connections() + CloudConnection(newId(), kind, user = account)) }
                }
                else -> throw IllegalArgumentException()
            }
        } finally {
            flight.unlock()
        }
    }

    suspend fun browse(id: String, folder: String?, cursor: String?): CloudDirectory {
        require((folder?.length ?: 0) <= 8192 && (cursor?.length ?: 0) <= 8192)
        if (id.startsWith("onedrive:")) {
            requireOneDrive(id)
            val directory = oneDrive.browse(id, folder, cursor)
            val rows = directory.folders.map { CloudEntry.folder(requireNotNull(it.id), it.name) } +
                directory.tracks.map {
                    CloudEntry(
                        key = requireNotNull(Uri.parse(it.contentUri).lastPathSegment),
                        name = it.fileName ?: it.title, folder = false, mime = it.mimeType, title = it.title,
                        artist = it.artist, album = it.album, durationMs = it.durationMs,
                    )
                }
            val siblings = rows + directory.companions.mapNotNull { (key, name) ->
                CloudEntry.sibling(key, name, null)?.takeIf { it.companionFile }
            }
            return cueFiles.expand(id, CloudDirectory(rows, directory.next, siblings), folder, cursor)
        }
        val source = source(id)
        val page = when (source.kind) {
            "googleDrive" -> google.browse(source.user, folder, cursor)
            in CloudMediaCatalog.kinds -> media(source).browse(folder, cursor)
            "webDav", "alist" -> source.webDav().browse(folder, cursor)
            "smb" -> source.smb().browse(folder, cursor)
            "sshfs" -> CloudDocumentTree(resolver, Uri.parse(source.endpoint)).browse(folder, cursor)
            else -> throw IllegalArgumentException()
        }
        return if (page.siblings.isEmpty()) page else if (source.kind == "googleDrive") {
            cueFiles.expand(id, page, folder, cursor)
        } else cueFiles.expand(id, page)
    }

    suspend fun resourceLyrics(track: app.echo.android.model.playback.EchoTrackRef, priority: String) =
        cueFiles.lyrics(track, priority)?.toChannel()

    suspend fun siblingEntries(id: String, key: String): List<CloudEntry> {
        if (id.startsWith("onedrive:")) return emptyList()
        val source = source(id)
        val parent = key.substringBeforeLast('/', "").ifEmpty { null }
        return when (source.kind) {
            "webDav", "alist" -> source.webDav().browse(parent, null).siblings
            "smb" -> source.smb().browse(parent, null).siblings
            else -> emptyList()
        }
    }

    suspend fun indexStatus(id: String, command: String?): Map<String, Any?> = edit.withLock {
        val connection = if (id.startsWith("onedrive:")) { requireOneDrive(id); null } else source(id)
        when (command) {
            "cancel" -> index.cancel(id)
            "start" -> index.start(id) { folder, cursor ->
                if (connection?.kind == "navidrome") {
                    val offset = cursor?.toInt() ?: 0
                    val page = navidrome(id).page(id, "tracks", null, null, "", offset, "alphabeticalByName")
                    @Suppress("UNCHECKED_CAST")
                    val entries = page.getValue("entries") as List<Map<String, Any?>>
                    CloudCatalogIndex.Page(entries, emptyList(), page["next"]?.toString())
                } else {
                    val page = browse(id, folder, cursor)
                    val (directories, songs) = page.entries.partition(CloudEntry::folder)
                    CloudCatalogIndex.Page(songs.map { it.toChannel(id) }, directories.map(CloudEntry::key), page.next)
                }
            }
        }
        index.status(id)
    }

    suspend fun indexedTracks(id: String, query: String, offset: Int): Map<String, Any?> {
        if (id.startsWith("onedrive:")) requireOneDrive(id) else source(id)
        return index.search(id, query, offset)
    }

    suspend fun remove(id: String) {
        if (id.startsWith("onedrive:")) {
            requireOneDrive(id)
            oneDrive.disconnectBrowse(id)
            index.remove(id)
            return
        }
        edit.withLock {
            val current = connections()
            if (current.any { it.id == id }) {
                if (id.startsWith(MobileNavidrome.prefix)) {
                    favoriteDownloads.remove(id)
                    if (lastQueue?.first == id) lastQueue = null
                    offline.removeSource(id)
                }
                replace(current.filterNot { it.id == id })
            }
        }
        catalogs.remove(id)
        index.remove(id)
        if (id.startsWith(MobileNavidrome.prefix)) reports.remove(id)
    }

    suspend fun stream(uri: Uri): CloudStream {
        require(uri.scheme == "echo-cloud" && uri.pathSegments.size == 2 && uri.query == null && uri.fragment == null)
        val (id, key) = uri.pathSegments
        if (uri.authority == "artwork") {
            val connection = source(id)
            return if (connection.kind == "navidrome") {
                if (offline.isArtworkKey(key)) throw CloudFailure("folderMissing")
                connection.navidrome().artworkStream(key, 320)
            } else media(connection).artworkStream(key, 320)
        }
        require(uri.authority == "track")
        if (id.startsWith("onedrive:")) {
            requireOneDrive(id)
            return CloudStream(oneDrive.resolveBrowseStream(id, key).toHttpUrl())
        }
        val source = source(id)
        return when (source.kind) {
            "googleDrive" -> google.stream(source.user, key)
            "navidrome" -> source.navidrome().stream(key, source.bitRate)
            in CloudMediaCatalog.kinds -> media(source).stream(key)
            else -> source.webDav().stream(key)
        }
    }

    suspend fun refreshStream(uri: Uri, rejected: CloudStream): CloudStream? {
        val id = uri.pathSegments.firstOrNull() ?: return null
        val saved = connections().firstOrNull { it.id == id }
        if (saved != null && saved.kind in CloudMediaCatalog.kinds) {
            val key = uri.pathSegments.last()
            return if (uri.authority == "artwork") media(saved).artworkStream(key, 320, rejected)
                else media(saved).stream(key, rejected)
        }
        if (rejected.url.host != "www.googleapis.com") return null
        val token = rejected.authorization?.takeIf { it.startsWith("Bearer ") }?.removePrefix("Bearer ") ?: return null
        google.clear(token)
        return stream(uri)
    }

    private suspend fun requireOneDrive(id: String) {
        oneDrive.load()
        if (oneDrive.connectedSourceId != id) throw CloudFailure("sourceMissing")
    }

    private fun source(id: String) = connections().firstOrNull { it.id == id } ?: throw CloudFailure("sourceMissing")

    private fun connections(): List<CloudConnection> {
        val json = secrets.get(key)?.let(::JSONArray) ?: return emptyList()
        return List(json.length()) { index ->
            val item = json.getJSONObject(index)
            CloudConnection(item.getString("id"), item.getString("kind"), item.optString("endpoint"),
                item.optString("user"), item.optString("password"), item.optInt("bitRate"),
                item.optBoolean("scrobble", true), item.optBoolean("apiKey"))
        }
    }

    private fun replace(connections: List<CloudConnection>) {
        val json = JSONArray()
        connections.forEach { json.put(it.json()) }
        val value = json.toString()
        secrets.set(key, value)
        if (secrets.get(key) != value) throw CloudFailure("saveFailed")
    }

    companion object {
        private const val key = "mobile_cloud_sources"
        private var instance: MobileCloudLibrary? = null

        @Synchronized
        fun get(context: Context): MobileCloudLibrary = instance
            ?: MobileCloudLibrary(context.applicationContext).also { instance = it }

        private fun newId(): String = UUID.randomUUID().toString()

        @Suppress("DEPRECATION")
        private fun oneDriveClientId(context: Context): String =
            context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
                .metaData?.getString("app.echo.OneDriveClientId").orEmpty()
    }
}

private class CloudConnection(
    val id: String,
    val kind: String,
    val endpoint: String = "",
    val user: String = "",
    private val password: String = "",
    val bitRate: Int = 0,
    val scrobble: Boolean = true,
    val apiKey: Boolean = false,
) {
    fun withPlayback(rate: Int, sendScrobbles: Boolean) =
        CloudConnection(id, kind, endpoint, user, password, rate, sendScrobbles, apiKey)

    fun webDav() = CloudWebDav(endpoint.toHttpUrl(), user, password)

    fun smb() = CloudSmb(endpoint, user, password)

    fun media() = CloudMediaCatalog(kind, id, endpoint.toHttpUrl(), user, password)

    fun navidrome(): MobileNavidrome {
        require(kind == "navidrome")
        return MobileNavidrome(endpoint.toHttpUrl(), user, password, apiKey)
    }

    fun json(): JSONObject = JSONObject().put("id", id).put("kind", kind)
        .put("endpoint", endpoint).put("user", user).put("password", password)
        .put("bitRate", bitRate).put("scrobble", scrobble).put("apiKey", apiKey)

    fun describe(): Map<String, Any> {
        val detail = when (kind) {
            "sshfs" -> Uri.parse(endpoint).lastPathSegment?.substringAfterLast('/')?.substringAfterLast(':').orEmpty()
            else -> if (endpoint.isNotEmpty()) Uri.parse(endpoint).authority.orEmpty() else user
        }
        return mapOf("id" to id, "kind" to kind, "name" to detail, "endpoint" to endpoint, "user" to user, "bitRate" to bitRate, "scrobble" to scrobble, "apiKey" to apiKey)
    }
}
