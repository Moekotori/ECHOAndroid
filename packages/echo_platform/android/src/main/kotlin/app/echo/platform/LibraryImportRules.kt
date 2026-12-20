package app.echo.platform

import app.echo.android.data.EchoSettingsStore
import app.echo.android.data.ScannedPlaylistRepository
import app.echo.android.data.withFolderIgnoredPaths
import app.echo.android.model.library.EchoDiscoveredPlaylist
import app.echo.android.model.library.LibraryFolderScanRules
import app.echo.android.model.library.LibraryScanOptions
import java.util.UUID

internal fun LibraryScanOptions.toWire() = mapOf(
    "minDurationMs" to minDurationMs, "minSizeBytes" to minSizeBytes,
    "excludeHiddenFolders" to excludeHiddenFolders, "excludeNonMusicFolders" to excludeNonMusicFolders,
    "allowedExtensions" to allowedExtensions.toList(), "blockedExtensions" to blockedExtensions.toList(),
    "excludedRelativePaths" to excludedRelativePaths.toList(), "excludedNameKeywords" to excludedNameKeywords.toList(),
)

internal fun scanOptions(values: Map<String, Any?>): LibraryScanOptions {
    fun strings(key: String) = (values.getValue(key) as List<*>).map { it as String }.toSet()
    return LibraryScanOptions(
        minDurationMs = (values.getValue("minDurationMs") as Number).toLong(),
        minSizeBytes = (values.getValue("minSizeBytes") as Number).toLong(),
        excludeHiddenFolders = values.getValue("excludeHiddenFolders") as Boolean,
        excludeNonMusicFolders = values.getValue("excludeNonMusicFolders") as Boolean,
        allowedExtensions = strings("allowedExtensions"), blockedExtensions = strings("blockedExtensions"),
        excludedRelativePaths = strings("excludedRelativePaths"), excludedNameKeywords = strings("excludedNameKeywords"),
    )
}

internal fun LibraryFolderScanRules.toWire() = mapOf(
    "watch" to watch, "importITunes" to importITunes, "importOtherPlaylists" to importOtherPlaylists,
    "ignoredPaths" to ignoredPaths,
)

internal fun folderRules(values: Map<String, Any?>) = LibraryFolderScanRules(
    watch = values.getValue("watch") as Boolean,
    importITunes = values.getValue("importITunes") as Boolean,
    importOtherPlaylists = values.getValue("importOtherPlaylists") as Boolean,
    ignoredPaths = (values.getValue("ignoredPaths") as String).also {
        require(it.length <= LibraryFolderScanRules.MaxIgnoredPathsLength)
    },
)

internal val newFolderRules = LibraryFolderScanRules(importITunes = true, importOtherPlaylists = true)

internal class LibraryPlaylistDiscovery(
    private val settings: EchoSettingsStore, val repository: ScannedPlaylistRepository,
) {
    private var candidates: Map<String, EchoDiscoveredPlaylist> = emptyMap()

    suspend fun discover(customTree: String?): Map<String, Any?> {
        val folders = settings.watchedLibraryTrees()
        val result = repository.discover(customTree?.let(::listOf) ?: folders.map { it.uri },
            settings.libraryScanOptions().withFolderIgnoredPaths(folders))
        val current = result.items.associateBy { UUID.randomUUID().toString() }
        candidates = current
        return mapOf("partial" to (result.truncated || result.unavailableDirectories > 0),
            "hasMore" to result.truncated,
            "items" to current.map { (id, item) ->
                mapOf("id" to id, "name" to item.name, "alreadyImported" to item.alreadyImported,
                    "matched" to (item.preview?.trackIds?.size ?: 0), "total" to (item.preview?.totalEntries ?: 0),
                    "error" to item.error)
            })
    }

    suspend fun import(id: String) {
        val item = candidates[id] ?: throw LibraryFailure("staleDiscovery", "Refresh the playlist search")
        repository.import(item)
        candidates = candidates - id
    }
}
