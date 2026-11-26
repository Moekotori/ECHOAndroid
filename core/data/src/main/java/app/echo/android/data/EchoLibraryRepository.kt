package app.echo.android.data

import android.content.Context
import androidx.annotation.StringRes
import androidx.room.withTransaction
import androidx.paging.Pager
import androidx.paging.PagingConfig
import androidx.paging.PagingData
import androidx.sqlite.db.SimpleSQLiteQuery
import app.echo.android.model.error.EchoErrorLog
import app.echo.android.model.error.EchoErrorSource
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.library.AlbumSortMode
import app.echo.android.model.library.AlbumSummary
import app.echo.android.model.library.ArtistSortMode
import app.echo.android.model.library.ArtistSummary
import app.echo.android.model.library.FolderSortMode
import app.echo.android.model.library.FolderSummary
import app.echo.android.model.library.LibraryTrackSortMode
import app.echo.android.model.library.LibraryTrackFilter
import app.echo.android.model.library.LibraryScanPhase
import app.echo.android.model.library.LibraryScanOptions
import app.echo.android.model.library.LibraryScanProgress
import app.echo.android.model.library.EchoPlaylist
import app.echo.android.model.library.PlaylistExportFormat
import app.echo.android.model.library.EchoTrackMetadataUpdate
import app.echo.android.model.library.LibrarySmartPlaylistKind
import app.echo.android.model.library.LibrarySource
import app.echo.android.smb.EchoSmbEndpoint
import app.echo.android.smb.EchoSmbScanner
import app.echo.android.model.library.LibraryStats
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.yield
import kotlin.coroutines.cancellation.CancellationException
import kotlin.coroutines.coroutineContext

class EchoLibraryRepository(
    internal val database: EchoLibraryDatabase,
    private val scanner: MediaStoreTrackScanner,
    private val documentTreeScanner: DocumentTreeTrackScanner,
    private val tagWriter: EmbeddedTagWriter? = null,
    internal val appContext: Context,
) {
    fun musicRelations() = LibraryMusicRelations(database, scanner::readAudioTagsFromUri)

    fun persistIncomingArtwork(bytes: ByteArray?): String? = scanner.persistLocalArtwork(bytes)

    val filePlaylists by lazy { FilePlaylistStore(appContext, database) }
    internal val playlistOrderStore by lazy { PlaylistOrderStore(appContext) }
    private fun text(@StringRes id: Int, vararg args: Any): String =
        if (args.isEmpty()) appContext.getString(id) else appContext.getString(id, *args)
    private val repositoryScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val albumGroupingMaintenance by lazy {
        LibraryAlbumGroupingMaintenance(database.trackDao(), DATABASE_BATCH_SIZE) { keys ->
            rebuildSummariesIfNeeded(database.trackDao(), keys)
        }
    }
    private val documentListings by lazy {
        DocumentTreeListingCache(java.io.File(appContext.cacheDir, "scan-saf-listings-v1.json"))
    }
    private val embeddedLyricsStore by lazy {
        EmbeddedLyricsStore(remoteEmbeddedLyricsDirectory(appContext.cacheDir))
    }

    private val maintenanceJob = repositoryScope.launch {
        delay(PINYIN_BACKFILL_START_DELAY_MS)
        refreshLegacyLibrarySearchIndex()
        backfillLocalFileTags()
        withContext(LibraryScanDispatchers.Limited) {
            backfillExtendedAudioMetadata(database, appContext.filesDir,
                scanner::readExtendedScanMetadata, scanner::persistLocalArtwork)
        }
        backfillAggregationKeys()
    }

    suspend fun clearLocalLibraryIndex() = withContext(Dispatchers.IO) {
        // Backfills can hold pre-clear entities; wait until they can no longer upsert them.
        maintenanceJob.cancelAndJoin()
        database.trackDao().clearLocalLibraryIndex()
    }

    suspend fun cleanupLocalLibrary(): LibraryHygieneResult = withContext(Dispatchers.IO) {
        val dao = database.trackDao()
        val locations = dao.localTrackLocations().map { row ->
            row.id to CueSheetPolicy.playbackUri(row.contentUri)
        }
        // Existence probes hit the ContentProvider per URI; batch them so large libraries
        // yield to cancellation between batches instead of one uninterrupted burst.
        val missing = ArrayList<String>()
        locations.chunked(LibraryHygienePolicy.MaxCheckBatch).forEach { chunk ->
            missing += LibraryHygienePolicy.missingIds(chunk, exists = ::localUriExists)
            yield()
        }
        val duplicates = LibraryHygienePolicy.duplicateGroups(
            dao.localTrackFingerprints().mapNotNull { row ->
                val fingerprint = row.fingerprint?.trim().orEmpty()
                if (fingerprint.isEmpty()) null else row.id to fingerprint
            },
        )
        val ids = LibraryHygienePolicy.idsToDelete(missing, duplicates)
        ids.chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.deleteScanBatch(chunk)
            yield()
        }
        LibraryHygieneResult(missingRemoved = missing.size, duplicatesRemoved = duplicates.sumOf { it.removeIds.size })
    }

    internal fun localUriExists(uri: String): Boolean {
        return uri.isNotBlank() && runCatching {
            val parsed = android.net.Uri.parse(uri)
            when (parsed.scheme) {
                "file" -> java.io.File(parsed.path.orEmpty()).exists()
                else -> appContext.contentResolver.openAssetFileDescriptor(parsed, "r")?.use { true } ?: false
            }
        }.getOrDefault(false)
    }

    fun pagedTracks(
        query: String? = null,
        sort: LibraryTrackSortMode = LibraryTrackSortMode.Title,
        filter: LibraryTrackFilter = LibraryTrackFilter(),
    ): Flow<PagingData<LibraryTrackEntity>> =
        flow {
            val dao = database.trackDao()
            val trimmedQuery = query?.trim().orEmpty()
            val matchQuery = substringFtsQuery(trimmedQuery)
            val useFts = matchQuery != null && canUseFts(dao, matchQuery, trimmedQuery)

            emitAll(
                Pager(
                    config = libraryTrackPagingConfig(),
                    pagingSourceFactory = {
                        sortedLibraryTrackPagingSource(database, trimmedQuery, matchQuery.takeIf { useFts }, sort, filter)
                    },
                ).flow,
            )
        }.flowOn(Dispatchers.IO)

    fun observeLibraryStats(): Flow<LibraryStats> =
        database.trackDao().observeLibraryStats()
            .flowOn(Dispatchers.IO)

    fun observeRecommendedTracks(limit: Int = RECOMMENDED_TRACK_LIMIT): Flow<List<LibraryTrackEntity>> =
        database.trackDao().observeRecommendedTracks(limit)
            .flowOn(Dispatchers.IO)

    fun observeRecentlyAddedAlbums(limit: Int = RECENT_ALBUM_LIMIT): Flow<List<AlbumSummary>> =
        database.trackDao().observeRecentlyAddedAlbums(limit)
            .flowOn(Dispatchers.IO)

    fun observeRecentlyPlayedTracks(limit: Int = 16): Flow<List<LibraryTrackEntity>> =
        database.trackDao().observeRecentlyPlayedTracks(limit.coerceAtLeast(1))
            .flowOn(Dispatchers.IO)

    fun observeAlbumListenStats(limit: Int = LISTEN_STATS_SEED_LIMIT): Flow<List<LibraryAlbumListenStatsRow>> =
        database.trackDao().observeAlbumListenStats(limit.coerceAtLeast(1))
            // GROUP BY 大查询在任何 join 表失效时都会重跑;结果没变就不向下游发射
            .distinctUntilChanged()
            .flowOn(Dispatchers.IO)

    fun pagedAlbums(
        query: String? = null,
        sort: AlbumSortMode = AlbumSortMode.Title,
    ): Flow<PagingData<AlbumSummary>> =
        Pager(
            config = defaultPagingConfig(enablePlaceholders = true),
            pagingSourceFactory = {
                database.trackDao().pageAlbums(query?.trim()?.takeIf { it.isNotBlank() }, sort.name)
            },
        ).flow

    fun pagedRemoteAlbums(
        query: String? = null,
        sort: AlbumSortMode = AlbumSortMode.Title,
    ): Flow<PagingData<AlbumSummary>> =
        Pager(
            config = defaultPagingConfig(enablePlaceholders = true),
            pagingSourceFactory = {
                database.trackDao().pageRemoteAlbums(query?.trim()?.takeIf { it.isNotBlank() }, sort.name)
            },
        ).flow

    fun pagedArtists(
        query: String? = null,
        sort: ArtistSortMode = ArtistSortMode.Name,
        showAlbumArtists: Boolean = false,
    ): Flow<PagingData<ArtistSummary>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                val search = query?.trim()?.takeIf { it.isNotBlank() }
                if (showAlbumArtists) database.trackDao().pageAlbumArtists(LibraryAlbumArtistQuery.artists(search, sort.name))
                else database.trackDao().pageArtists(search, sort.name)
            },
        ).flow

    fun pagedGenres(
        query: String? = null,
        sort: app.echo.android.model.library.GenreSortMode = app.echo.android.model.library.GenreSortMode.Name,
    ): Flow<PagingData<app.echo.android.model.library.GenreSummary>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                database.trackDao().pageGenres(query?.trim()?.takeIf { it.isNotBlank() }, sort.name)
            },
        ).flow

    fun pagedComposers(
        query: String? = null,
        sort: app.echo.android.model.library.GenreSortMode = app.echo.android.model.library.GenreSortMode.Name,
    ): Flow<PagingData<app.echo.android.model.library.GenreSummary>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                database.trackDao().pageComposers(query?.trim()?.takeIf { it.isNotBlank() }, sort.name)
            },
        ).flow

    fun pagedComposerTracks(composerKey: String): Flow<PagingData<LibraryTrackEntity>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = { database.trackDao().pageTracksByComposer(composerKey) },
        ).flow

    fun pagedGenreTracks(genreKey: String): Flow<PagingData<LibraryTrackEntity>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = { database.trackDao().pageTracksByGenre(genreKey) },
        ).flow

    fun pagedFolders(
        query: String? = null,
        sort: FolderSortMode = FolderSortMode.Path,
    ): Flow<PagingData<FolderSummary>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                database.trackDao().pageFolders(query?.trim()?.takeIf { it.isNotBlank() }, sort.name)
            },
        ).flow

    suspend fun searchLocalLibrary(
        query: String,
        limitPerType: Int = SEARCH_RESULT_LIMIT_PER_TYPE,
    ): LocalLibrarySearchResults = coroutineScope {
        val trimmedQuery = query.trim()
        if (trimmedQuery.isBlank()) return@coroutineScope LocalLibrarySearchResults()
        val dao = database.trackDao()
        // Independent Room reads can run concurrently; cancellation still belongs to this search.
        val albums = async { dao.searchAlbumsIndexed(LibrarySummarySearchQuery.searchAllAlbums(trimmedQuery, limitPerType)) }
        val artists = async { dao.searchArtists(trimmedQuery, limitPerType) }
        val matchQuery = substringFtsQuery(trimmedQuery)
        val useFts = matchQuery != null && canUseFts(dao, matchQuery, trimmedQuery)
        val tracks = dao.queryTracks(LibraryTrackQueryBuilder.boundQuery(
            trimmedQuery, matchQuery.takeIf { useFts }, LibraryTrackSortMode.Title, limit = limitPerType,
        ))
        LocalLibrarySearchResults(
            tracks = tracks,
            albums = albums.await(),
            artists = artists.await(),
        )
    }

    fun pagedAlbumTracks(albumKey: String): Flow<PagingData<LibraryTrackEntity>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                val remoteAlbum = RemoteAlbumKey.parse(albumKey)
                if (remoteAlbum == null) {
                    database.trackDao().pageTracksByAlbum(albumKey)
                } else {
                    database.trackDao().pageTracksByRemoteAlbum(remoteAlbum.source, remoteAlbum.albumKey)
                }
            },
        ).flow

    fun pagedArtistAlbums(artistKey: String): Flow<PagingData<AlbumSummary>> =
        Pager(config = defaultPagingConfig(), pagingSourceFactory = {
            if (LibraryAlbumArtistQuery.owns(artistKey)) database.trackDao().pageAlbumsByAlbumArtist(LibraryAlbumArtistQuery.albums(artistKey))
            else database.trackDao().pageAlbumsByArtist(artistKey)
        }).flow

    fun observeArtistSummary(artistKey: String): Flow<ArtistSummary?> =
        if (LibraryAlbumArtistQuery.owns(artistKey)) database.trackDao().observeAlbumArtistSummary(LibraryAlbumArtistQuery.summary(artistKey))
        else database.trackDao().observeArtistSummary(artistKey)

    fun pagedArtistTracks(artistKey: String, query: String? = null, sort: LibraryTrackSortMode = LibraryTrackSortMode.Album): Flow<PagingData<LibraryTrackEntity>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = {
                val search = query?.trim()?.takeIf { it.isNotEmpty() }
                if (LibraryAlbumArtistQuery.owns(artistKey)) database.trackDao().pageTracksSorted(LibraryAlbumArtistQuery.tracks(artistKey, search, sort.name))
                else database.trackDao().pageTracksByArtist(artistKey, search, sort.name)
            },
        ).flow

    fun pagedFolderTracks(folderKey: String): Flow<PagingData<LibraryTrackEntity>> =
        Pager(
            config = defaultPagingConfig(),
            pagingSourceFactory = { database.trackDao().pageTracksByFolder(folderKey) },
        ).flow

    fun observeLocalPlaylists(): Flow<List<EchoPlaylist>> =
        combine(
            database.playlistDao().observeAllPlaylists(),
            database.playlistDao().observeFavoriteTrackIds(),
            database.playlistDao().observeFavoriteAlbums(1),
            combine(database.trackDao().observeSmartPlaylistStats(), database.playlistDao().observeHiddenBuiltinPlaylists(),
                LibrarySmartPlaylistPolicy::pinned),
            combine(database.experienceDao().observeSmartPlaylists(), database.experienceDao().observeHomePins()) { rows, ids ->
                val pins = ids.toSet()
                rows.map { it.toEchoPlaylist().copy(pinnedToHome = it.id in pins) }
            },
        ) { playlists, favoriteIds, favoriteAlbums, builtinSmart, customSmart ->
            val liked = LibraryFavoritePolicy.likedSongsPlaylist(
                trackCount = favoriteIds.size,
                artworkUri = favoriteAlbums.firstOrNull()?.artworkUri,
            )
            listOf(liked) + builtinSmart + customSmart + playlists.map { it.toEchoPlaylist() }
                .filterNot { it.isLikedSongs || it.isSmartPlaylist }
        }.flowOn(Dispatchers.IO)

    fun observeFavoriteTrackIds(): Flow<Set<String>> =
        database.playlistDao().observeFavoriteTrackIds()
            .map { ids -> ids.toSet() }
            .flowOn(Dispatchers.IO)

    fun observeLikedAlbums(limit: Int = LibraryFavoritePolicy.FavoriteAlbumLimit): Flow<List<AlbumSummary>> =
        database.likedAlbumDao().observeLikedAlbums(limit.coerceAtLeast(1)).distinctUntilChanged()

    fun pagedLikedAlbums(query: String): Flow<PagingData<AlbumSummary>> =
        Pager(config = defaultPagingConfig(), pagingSourceFactory = {
            database.likedAlbumDao().pageLikedAlbums(query.trim().takeIf(String::isNotEmpty))
        }).flow

    fun observeLikedAlbum(albumKey: String): Flow<Boolean?> =
        database.likedAlbumDao().observeLiked(albumKey).distinctUntilChanged()

    suspend fun setLikedAlbum(albumKey: String, liked: Boolean) {
        val dao = database.likedAlbumDao()
        if (liked) dao.like(LibraryLikedAlbumEntity(albumKey, System.currentTimeMillis()))
        else dao.unlike(albumKey)
    }

    suspend fun restoreBuiltinPlaylists() = database.playlistDao().restoreBuiltinPlaylists()

    fun pagedPlaylistTracks(playlistId: String): Flow<PagingData<LibraryTrackEntity>> = orderedPlaylistPaging(playlistId)

    suspend fun toggleFavorite(trackId: String): Boolean {
        val id = trackId.trim()
        if (id.isEmpty() || FilePlaylistStore.ownsTrack(id)) return false
        val dao = database.playlistDao()
        return if (dao.isFavorite(id)) {
            dao.deleteFavorite(id)
            false
        } else {
            dao.upsertFavorite(
                LibraryFavoriteEntity(
                    trackId = id,
                    favoritedAtEpochMs = System.currentTimeMillis(),
                ),
            )
            true
        }
    }

    suspend fun exportBackupPlaylists(): List<app.echo.android.model.backup.EchoBackupPlaylist> {
        val dao = database.playlistDao()
        return dao.getPlaylistsBySource(LibrarySource.MediaStore.id).map { playlist ->
            val tracks = dao.getPlaylistTracksForPlayback(playlist.id, 10_000)
            val rule = database.experienceDao().rule(playlist.id)
            app.echo.android.model.backup.EchoBackupPlaylist(
                name = playlist.name,
                smartRule = rule?.toRule(),
                pinnedToHome = rule?.pinned ?: false,
                tracks = tracks.map { track ->
                    app.echo.android.model.backup.EchoBackupTrackRef(
                        title = track.title,
                        artist = track.artist,
                        relativePath = track.relativePath,
                        durationMs = track.durationMs,
                    )
                },
            )
        }
    }

    suspend fun matchSetlist(setlist: app.echo.android.model.library.ArtistSetlist): app.echo.android.model.library.ArtistSetlist {
        val rows = database.trackDao().getLocalM3uMatchRows().map { row ->
            SetlistMatchRow(
                id = row.id,
                title = row.title,
                artist = row.artist,
                normalizedTitle = row.title.normalizedSetlistTitle(),
                normalizedArtist = row.artist.normalizedSetlistTitle(),
            )
        }
        return SetlistMatchPolicy.match(setlist, rows)
    }

    suspend fun exportBackupFavorites(): List<app.echo.android.model.backup.EchoBackupTrackRef> {
        val ids = database.playlistDao().getFavoriteTrackIds()
        if (ids.isEmpty()) return emptyList()
        val rows = database.trackDao().getLocalM3uMatchRows().associateBy { it.id }
        return ids.mapNotNull { id ->
            val row = rows[id] ?: return@mapNotNull null
            app.echo.android.model.backup.EchoBackupTrackRef(
                title = row.title,
                artist = row.artist,
                relativePath = row.relativePath,
            )
        }
    }

    suspend fun restoreBackupCatalog(
        playlists: List<app.echo.android.model.backup.EchoBackupPlaylist>,
        favorites: List<app.echo.android.model.backup.EchoBackupTrackRef>,
    ): app.echo.android.model.backup.EchoBackupRestoreResult {
        val rows = withContext(Dispatchers.IO) {
            resolveLibraryFileNames(appContext.contentResolver, database.trackDao().getLocalM3uMatchRows())
        }
        var matched = 0
        var missing = 0
        fun resolve(track: app.echo.android.model.backup.EchoBackupTrackRef): String? {
            val id = EchoBackupCodec.matchTrackId(track, rows)
            if (id == null) {
                missing++
                return null
            }
            matched++
            return id
        }
        var playlistsRestored = 0
        val existing = database.playlistDao().getPlaylistsBySource(LibrarySource.MediaStore.id)
        playlists.forEach { playlist ->
            val smartRule = playlist.smartRule
            if (smartRule != null) {
                val current = existing.firstOrNull { it.name.equals(playlist.name, true) && it.id.startsWith(app.echo.android.model.library.EchoSmartPlaylistRule.IdPrefix) }
                val restored = saveSmartPlaylist(current?.id, playlist.name, smartRule)
                if (playlist.pinnedToHome) pinSmartPlaylistToHome(restored.id, true)
                playlistsRestored++
                return@forEach
            }
            val trackIds = playlist.tracks.mapNotNull(::resolve)
            val current = existing.firstOrNull { it.name.equals(playlist.name, ignoreCase = true) && !it.id.startsWith(app.echo.android.model.library.EchoSmartPlaylistRule.IdPrefix) }
            val record = if (current != null) {
                LibraryPlaylistRecord(
                    id = current.id,
                    name = current.name,
                    trackIds = (database.playlistDao().getPlaylistTrackIds(current.id) + trackIds).distinct(),
                    artworkUri = current.artworkUri,
                    updatedAtEpochMs = System.currentTimeMillis(),
                )
            } else {
                val created = createLocalPlaylist(playlist.name) ?: return@forEach
                LibraryPlaylistRecord(
                    id = created.id,
                    name = created.name,
                    trackIds = trackIds,
                    updatedAtEpochMs = System.currentTimeMillis(),
                )
            }
            persistPlaylistRecord(record)
            playlistsRestored++
        }
        var favoritesRestored = 0
        val liked = database.playlistDao().getFavoriteTrackIds().toSet()
        val playlistDao = database.playlistDao()
        favorites.forEach { track ->
            val id = resolve(track) ?: return@forEach
            if (id !in liked) {
                playlistDao.upsertFavorite(
                    LibraryFavoriteEntity(
                        trackId = id,
                        favoritedAtEpochMs = System.currentTimeMillis(),
                    ),
                )
            }
            favoritesRestored++
        }
        return app.echo.android.model.backup.EchoBackupRestoreResult(
            playlistsRestored = playlistsRestored,
            favoritesRestored = favoritesRestored,
            tracksMatched = matched,
            tracksMissing = missing,
        )
    }

    suspend fun createLocalPlaylist(name: String): EchoPlaylist? {
        val now = System.currentTimeMillis()
        val playlistId = LibraryPlaylistPolicy.newLocalPlaylistId(now, java.util.UUID.randomUUID().toString())
        val next = LibraryPlaylistPolicy.create(
            catalog = LibraryPlaylistCatalog(),
            name = name,
            id = playlistId,
            nowEpochMs = now,
        )
        val created = next.playlists.singleOrNull() ?: return null
        persistPlaylistRecord(created)
        return created.toEchoPlaylist()
    }

    suspend fun renameLocalPlaylist(playlistId: String, name: String): Boolean {
        val normalized = LibraryPlaylistPolicy.normalizeName(name) ?: return false
        return database.withTransaction {
            val dao = database.playlistDao()
            val playlist = dao.getPlaylist(playlistId) ?: return@withTransaction false
            if (!EchoPlaylist(playlist.id, playlist.name, source = playlist.source).canEdit || playlist.name == normalized) return@withTransaction false
            dao.setName(playlistId, normalized, System.currentTimeMillis())
            true
        }
    }

    suspend fun deleteLocalPlaylist(playlistId: String): Boolean {
        LibrarySmartPlaylistKind.fromId(playlistId)?.let { kind ->
            database.playlistDao().hideBuiltinPlaylist(LibraryHiddenBuiltinPlaylistEntity(kind.id))
            return true
        }
        if (FilePlaylistStore.owns(playlistId)) return filePlaylists.delete(playlistId)
        if (playlistId.startsWith(app.echo.android.model.library.EchoSmartPlaylistRule.IdPrefix)) {
            database.withTransaction {
                database.experienceDao().deleteRule(playlistId)
                database.playlistDao().deletePlaylist(playlistId)
            }
            return true
        }
        if (!isLocalManagedPlaylist(playlistId)) return false
        val catalog = loadPlaylistCatalog(playlistId) ?: return false
        val next = LibraryPlaylistPolicy.delete(catalog, playlistId)
        if (next.playlists.isNotEmpty()) return false
        database.playlistDao().deletePlaylist(playlistId)
        return true
    }

    suspend fun deleteRemoteLibrarySource(source: String) {
        val trimmed = source.trim()
        if (trimmed.isEmpty()) return
        if (!LibraryScanPolicy.isRemoteLibrarySource(trimmed)) return
        val dao = database.trackDao()
        val ids = dao.getIdsFromSource(trimmed)
        ids.chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.deleteFavoritesByTrackIds(chunk)
            dao.deleteScanBatch(chunk)
            yield()
        }
        database.playlistDao().getPlaylistIdsFromSource(trimmed)
            .forEach { playlistId -> database.playlistDao().deletePlaylist(playlistId) }
    }

    suspend fun addTrackToLocalPlaylist(playlistId: String, trackId: String): Boolean {
        if (LibraryFavoritePolicy.isLikedSongsId(playlistId)) {
            val id = trackId.trim()
            if (id.isEmpty()) return false
            if (database.playlistDao().isFavorite(id)) return false
            return toggleFavorite(id)
        }
        return addTracksToPlaylist(playlistId, listOf(trackId.trim())) > 0
    }

    suspend fun removeTrackFromLocalPlaylist(playlistId: String, trackId: String): Boolean {
        if (FilePlaylistStore.owns(playlistId)) return filePlaylists.remove(playlistId, trackId)
        if (LibraryFavoritePolicy.isLikedSongsId(playlistId)) {
            val id = trackId.trim()
            if (id.isEmpty()) return false
            if (!database.playlistDao().isFavorite(id)) return false
            toggleFavorite(id)
            return true
        }
        return database.withTransaction {
            val dao = database.playlistDao()
            val playlist = dao.getPlaylist(playlistId) ?: return@withTransaction false
            if (!EchoPlaylist(playlist.id, playlist.name, source = playlist.source).canEdit) return@withTransaction false
            val changed = dao.removeMember(playlistId, trackId.trim()) > 0
            if (changed) dao.refreshMembershipSummary(playlistId, System.currentTimeMillis())
            changed
        }
    }

    suspend fun reorderLocalPlaylistTracks(
        playlistId: String,
        fromIndex: Int,
        toIndex: Int,
    ): Boolean {
        if (!isLocalManagedPlaylist(playlistId)) return false
        val catalog = loadPlaylistCatalog(playlistId) ?: return false
        val next = LibraryPlaylistPolicy.reorderTracks(
            catalog = catalog,
            playlistId = playlistId,
            fromIndex = fromIndex,
            toIndex = toIndex,
            nowEpochMs = System.currentTimeMillis(),
        )
        val updated = next.playlists.singleOrNull() ?: return false
        if (updated.trackIds == catalog.playlists.single().trackIds) return false
        persistPlaylistRecord(updated)
        return true
    }

    private fun isLocalManagedPlaylist(playlistId: String): Boolean {
        val id = playlistId.trim()
        if (id.isEmpty()) return false
        if (LibraryFavoritePolicy.isLikedSongsId(id)) return false
        if (LibrarySmartPlaylistPolicy.isSmartPlaylistId(id)) return false
        if (id.startsWith("${LibrarySource.Subsonic.id}:")) return false
        if (id.startsWith("${LibrarySource.WebDav.id}:")) return false
        return true
    }

    private suspend fun loadPlaylistCatalog(playlistId: String): LibraryPlaylistCatalog? {
        val playlist = database.playlistDao().getPlaylist(playlistId) ?: return null
        val trackIds = database.playlistDao().getPlaylistTrackIds(playlistId)
        return LibraryPlaylistCatalog(
            playlists = listOf(
                LibraryPlaylistRecord(
                    id = playlist.id,
                    name = playlist.name,
                    trackIds = trackIds,
                    artworkUri = playlist.artworkUri,
                    updatedAtEpochMs = playlist.updatedAtEpochMs,
                ),
            ),
        )
    }

    private suspend fun syncSubsonicPlaylists(
        endpoint: SubsonicEndpoint,
        client: SubsonicClient,
        source: String,
        onTrackIds: (List<String>) -> Unit,
    ): Boolean {
        var complete = true
        val remotePlaylists = try {
            withContext(LibraryScanDispatchers.Remote) {
                client.fetchPlaylists()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Throwable) {
            EchoErrorLog.record(
                EchoErrorSource.Library,
                error.message ?: "Subsonic playlist sync failed.",
                throwable = error,
            )
            return false
        }
        val dao = database.playlistDao()
        val userLibrary = SubsonicUserLibrary(database, appContext)
        val now = System.currentTimeMillis()
        for (chunk in remotePlaylists.chunked(SubsonicSyncPolicy.PlaylistFetchConcurrency)) {
            coroutineContext.ensureActive()
            subsonicUserStateGate.withLock {
                val fetched = coroutineScope {
                    chunk.map { playlist ->
                        async(LibraryScanDispatchers.Remote) {
                            val songs = try {
                                client.fetchPlaylistSongs(playlist.id)
                            } catch (cancelled: CancellationException) {
                                throw cancelled
                            } catch (_: Throwable) {
                                null
                            }
                            playlist to songs
                        }
                    }.awaitAll()
                }
                for ((playlist, songsOrNull) in fetched) {
                    val localId = "${endpoint.sourceId}:playlist:${playlist.id}"
                    val songs = songsOrNull
                    if (songs == null) { complete = false; continue }
                    userLibrary.index(endpoint, songs.map { it.toLibraryTrackEntity(endpoint, now).toEchoTrack() })
                    val trackIds = songs.map { "${endpoint.sourceId}:song:${it.id}" }
                    onTrackIds(trackIds)
                    val incomingName = playlist.name.ifBlank { "Playlist" }
                    val existing = dao.getPlaylist(localId)
                    val existingTrackIds = existing?.let { dao.getPlaylistTrackIds(localId) }
                    val artworkUri = playlist.coverArt?.let(client::coverArtUrl)
                        ?: trackIds.firstOrNull()?.let { trackId -> database.trackDao().getTrackById(trackId)?.artworkUri }
                    if (
                        existing?.artworkUri == artworkUri && !SubsonicSyncPolicy.shouldRewriteSyncedPlaylist(
                            existingName = existing?.name,
                            existingTrackIds = existingTrackIds,
                            incomingName = incomingName,
                            incomingTrackIds = trackIds,
                        )
                    ) {
                        continue
                    }
                    dao.replacePlaylist(
                        playlist = LibraryPlaylistEntity(
                            id = localId,
                            name = incomingName,
                            source = source,
                            artworkUri = artworkUri,
                            trackCount = trackIds.size,
                            updatedAtEpochMs = now,
                        ),
                        tracks = trackIds.mapIndexed { position, trackId ->
                            LibraryPlaylistTrackEntity(
                                playlistId = localId,
                                trackId = trackId,
                                position = position,
                            )
                        },
                    )
                }
            }
        }
        subsonicUserStateGate.withLock {
            val currentIds = withContext(LibraryScanDispatchers.Remote) { client.fetchPlaylists() }
                .mapTo(HashSet()) { "${endpoint.sourceId}:playlist:${it.id}" }
            dao.getPlaylistIdsFromSource(source).filterNot(currentIds::contains)
                .forEach { leftoverId -> dao.deletePlaylist(leftoverId) }
        }
        return complete
    }

    private suspend fun persistPlaylistRecord(record: LibraryPlaylistRecord) {
        val artworkUri = record.artworkUri
            ?: record.trackIds.firstOrNull()
                ?.let { trackId -> database.trackDao().getTrackById(trackId)?.artworkUri }
        database.playlistDao().replacePlaylist(
            playlist = LibraryPlaylistEntity(
                id = record.id,
                name = record.name,
                source = LibrarySource.MediaStore.id,
                artworkUri = artworkUri,
                trackCount = record.trackIds.size,
                updatedAtEpochMs = record.updatedAtEpochMs,
            ),
            tracks = LibraryPlaylistPolicy.trackMemberships(record).map { (trackId, position) ->
                LibraryPlaylistTrackEntity(
                    playlistId = record.id,
                    trackId = trackId,
                    position = position,
                )
            },
        )
    }

    suspend fun albumTracks(albumKey: String): List<LibraryTrackEntity> =
        RemoteAlbumKey.parse(albumKey)?.let { remoteAlbum ->
            database.trackDao().getTracksByRemoteAlbum(remoteAlbum.source, remoteAlbum.albumKey)
        } ?: database.trackDao().getTracksByAlbum(albumKey)

    suspend fun reorderAlbumTracks(albumKey: String, fromIndex: Int, toIndex: Int): Boolean {
        if (RemoteAlbumKey.parse(albumKey) != null) return false
        val dao = database.trackDao()
        val tracks = dao.getTracksByAlbum(albumKey)
        val rows = tracks.map { AlbumTrackOrderRow(it.id, it.discNumber, it.trackNumber) }
        val next = LibraryAlbumTrackOrderPolicy.reorder(rows, fromIndex, toIndex)
        if (next == rows) return false
        val now = System.currentTimeMillis()
        val byId = tracks.associateBy { it.id }
        val updates = next.mapNotNull { row ->
            val current = byId[row.id] ?: return@mapNotNull null
            if (current.trackNumber == row.trackNumber) return@mapNotNull null
            current.copy(
                trackNumber = row.trackNumber,
                metadataEditedAtEpochMs = now,
            ).withFingerprint()
        }
        if (updates.isEmpty()) return false
        updates.chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.upsertBatchWithFts(chunk)
            yield()
        }
        return true
    }

    suspend fun artistTracks(artistKey: String): List<LibraryTrackEntity> =
        if (LibraryAlbumArtistQuery.owns(artistKey)) database.trackDao().queryTracks(LibraryAlbumArtistQuery.tracks(artistKey))
        else database.trackDao().getTracksByArtist(artistKey)

    suspend fun queueAroundTrack(
        query: String?,
        anchorTrackId: String,
        selectedLibrarySource: String = EchoLibrarySelectedSource.Local,
        limit: Int = TRACK_QUEUE_LIMIT,
        sort: LibraryTrackSortMode = LibraryTrackSortMode.Title,
        filter: LibraryTrackFilter = LibraryTrackFilter(),
        after: LibrarySongQueuePage.Cursor? = null,
    ): LibrarySongQueuePage = withContext(Dispatchers.IO) {
        // Membership and the window must see the same favorites/hidden/stats snapshot.
        database.withTransaction {
            val dao = database.trackDao()
            val safeLimit = limit.coerceIn(1, TRACK_QUEUE_LIMIT)
            val local = LibraryPlaybackQueuePolicy.usesLocalTrackQueue(selectedLibrarySource)
            val activeFilter = if (local) filter else LibraryTrackFilter()
            val trimmed = query?.trim().orEmpty()
            val match = substringFtsQuery(trimmed)
            val useFts = match != null && canUseFts(dao, match, trimmed)
            fun orderedIds(limit: Int? = null, offset: Int = 0) = LibraryTrackQueryBuilder.boundQuery(
                trimmed, match.takeIf { useFts }, sort, localSources = local, filter = activeFilter,
                idsOnly = true, limit = limit, offset = offset,
            )
            val offset = if (after == null) {
                // Do not put an excluded or hidden stale UI item back into a filtered queue.
                val index = findLibraryTrackIndex(database, orderedIds(), anchorTrackId)
                    ?: return@withTransaction LibrarySongQueuePage(emptyList())
                LibraryPlaybackQueuePolicy.windowOffset(index, safeLimit)
            } else {
                val previousOffset = (after.nextOffset - 1).coerceAtLeast(0)
                val atPreviousOffset = database.query(orderedIds(limit = 1, offset = previousOffset)).use { cursor ->
                    cursor.moveToFirst() && cursor.getString(0) == after.lastTrackId
                }
                if (atPreviousOffset) after.nextOffset
                else findLibraryTrackIndex(database, orderedIds(), after.lastTrackId)?.plus(1) ?: previousOffset
            }
            val candidates = dao.queryOrderedTrackWindow(orderedIds(limit = safeLimit + 1, offset = offset))
            val tracks = candidates.take(safeLimit).map(LibraryTrackEntity::toEchoTrack)
            val next = if (candidates.size > safeLimit) {
                LibrarySongQueuePage.Cursor(tracks.last().id, offset + tracks.size)
            } else null
            LibrarySongQueuePage(tracks, next)
        }
    }

    suspend fun albumSummaryForTrack(trackId: String): AlbumSummary? {
        val track = database.trackDao().getTrackById(trackId) ?: return null
        return if (LibraryScanPolicy.isLocalLibrarySource(track.source)) {
            database.trackDao().getAlbumSummary(track.albumKey())
        } else {
            database.trackDao().getRemoteAlbumSummary(track.source, track.albumKey())
        }
    }

    suspend fun artistSummaryForTrack(trackId: String): ArtistSummary? {
        val track = database.trackDao().getTrackById(trackId) ?: return null
        return database.trackDao().getArtistSummary(track.artistKey())
    }

    /** One bounded query for all explicit artist credits, preserving tag order. */
    suspend fun contributingArtists(trackId: String, fallbackName: String, artworkUri: String?): List<ArtistSummary> =
        withContext(Dispatchers.IO) {
            val dao = database.trackDao()
            val track = dao.getTrackById(trackId)
            val targets = LibraryArtistPolicy.names(track?.artist?.takeIf { it.isNotBlank() } ?: fallbackName).take(100)
                .mapNotNull { artistNavigationTarget(it, track?.artworkUri ?: artworkUri) }
            if (targets.isEmpty()) return@withContext emptyList()
            val indexed = dao.getArtistSummaries(targets.map { it.artistKey }).associateBy { it.artistKey }
            targets.map { target ->
                indexed[target.artistKey]?.let { it.copy(artworkUri = it.artworkUri ?: target.artworkUri) } ?: target
            }
        }

    suspend fun trackForLyrics(trackId: String): LibraryTrackEntity? =
        database.trackDao().getTrackById(trackId)

    suspend fun trackById(trackId: String): LibraryTrackEntity? =
        if (FilePlaylistStore.ownsTrack(trackId)) filePlaylists.track(trackId) else database.trackDao().getTrackById(trackId)

    suspend fun tracksByIds(ids: List<String>): List<app.echo.android.model.library.EchoTrack> {
        if (ids.isEmpty()) return emptyList()
        val found = database.trackDao().getTracksByIds(ids.distinct()).associateBy { it.id }
        return ids.mapNotNull { found[it]?.toEchoTrack() }
    }

    suspend fun readEmbeddedLyrics(trackId: String): String? = withContext(LibraryScanDispatchers.Limited) {
        val track = database.trackDao().getTrackById(trackId) ?: return@withContext null
        if (track.source.startsWith("smb:") || track.source.startsWith("webdav:")) {
            return@withContext readCachedRemoteEmbeddedLyrics(appContext.cacheDir, track)
        }
        val uri = android.net.Uri.parse(
            CueSheetPolicy.playbackUri(track.contentUri),
        )
        try {
            appContext.contentResolver.openInputStream(uri)?.use { input ->
                readLocalAudioTags(input)?.lyrics?.takeIf { it.isNotBlank() }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            null
        }
    }

    suspend fun trackByContentUri(contentUri: String): LibraryTrackEntity? =
        database.trackDao().getTrackByContentUri(contentUri)

    suspend fun updateTrackMetadata(update: EchoTrackMetadataUpdate): TrackMetadataUpdateResult {
        val dao = database.trackDao()
        val current = dao.getTrackById(update.trackId)
            ?: return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        val editedAt = System.currentTimeMillis()
        val updated = current.withUserMetadata(update, editedAt)
        val fields = try {
            fieldsForWrite(updated, lyricsText = update.lyrics, artworkUri = update.artworkUri).copy(
                genreModified = update.genre != null,
                composerModified = update.composer != null,
            )
        } catch (_: EmbeddedArtworkEncodingException) {
            return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        }
        return writeTagsThenUpdateIndex(writeFile = { writeEmbeddedTags(current, fields) }) { fileWrite ->
            database.withTransaction {
                val latest = dao.getTrackById(update.trackId)?.takeIf { it.contentUri == current.contentUri }
                    ?: return@withTransaction false
                val next = latest.withUserMetadata(update, editedAt)
                if (!latest.hasSameUserMetadata(next)) {
                    dao.upsertBatchWithFts(listOf(next))
                    var summaryKeys = latest.toSummaryKeySet() + next.toSummaryKeySet()
                    if (next.albumKey != latest.albumKey && LibraryScanPolicy.isLocalLibrarySource(next.source)) {
                        val regrouped = albumGroupingMaintenance.reconcileAlbums(
                            listOfNotNull(
                                LibraryAlbumGrouping.albumNameForKey(latest.normalizedAlbum),
                                LibraryAlbumGrouping.albumNameForKey(next.normalizedAlbum),
                            ).toSet(),
                            LibraryAlbumGrouping.groupingFolders(listOf(latest.relativePath, next.relativePath)),
                        )
                        summaryKeys += regrouped.toSummaryKeySet()
                    }
                    rebuildSummariesIfNeeded(dao, summaryKeys)
                }
                persistWrittenFileStats(dao, latest, fileWrite)
                true
            }
        }
    }

    suspend fun writeReplayGainTrackGain(trackId: String, gainDb: Float): EmbeddedTagWriteResult {
        val dao = database.trackDao()
        val current = dao.getTrackById(trackId) ?: return EmbeddedTagWriteResult.Failed
        val writer = tagWriter ?: return EmbeddedTagWriteResult.NotLocal
        val fields = writer.fieldsForWrite(current).copy(replayGainTrackGainDb = gainDb)
        val fileWrite = writeEmbeddedTags(current, fields)
        persistWrittenFileStats(dao, current, fileWrite)
        return fileWrite
    }

    suspend fun writeEmbeddedTagsForTrack(
        trackId: String,
        lyricsText: String? = null,
        artworkUri: String? = null,
        composerModified: Boolean = false,
        genreModified: Boolean = false,
    ): EmbeddedTagWriteResult {
        val dao = database.trackDao()
        val current = dao.getTrackById(trackId) ?: return EmbeddedTagWriteResult.Failed
        val fields = try {
            fieldsForWrite(current, lyricsText = lyricsText, artworkUri = artworkUri).copy(
                composerModified = composerModified,
                genreModified = genreModified,
            )
        } catch (_: EmbeddedArtworkEncodingException) {
            return EmbeddedTagWriteResult.Failed
        }
        val fileWrite = writeEmbeddedTags(current, fields)
        persistWrittenFileStats(dao, current, fileWrite)
        return fileWrite
    }

    suspend fun embeddedTagWritePreflight(trackId: String): EmbeddedTagWriteResult? {
        val track = database.trackDao().getTrackById(trackId) ?: return EmbeddedTagWriteResult.Failed
        val writer = tagWriter ?: return EmbeddedTagWriteResult.NotLocal
        return writer.preflight(track)
    }

    private suspend fun writeEmbeddedTags(
        track: LibraryTrackEntity,
        fields: AudioTagFields,
    ): EmbeddedTagWriteResult {
        val writer = tagWriter ?: return EmbeddedTagWriteResult.NotLocal
        return writer.write(track, fields)
    }

    private suspend fun persistWrittenFileStats(
        dao: LibraryTrackDao,
        track: LibraryTrackEntity,
        fileWrite: EmbeddedTagWriteResult,
    ) {
        val written = fileWrite as? EmbeddedTagWriteResult.Written ?: return
        val latest = dao.getTrackById(track.id) ?: return
        val stamped = latest.copy(
            sizeBytes = written.sizeBytes,
            dateModifiedSeconds = written.dateModifiedSeconds,
        ).withFingerprint()
        if (stamped.fingerprint == latest.fingerprint &&
            stamped.sizeBytes == latest.sizeBytes &&
            stamped.dateModifiedSeconds == latest.dateModifiedSeconds
        ) {
            return
        }
        dao.upsertBatchWithFts(listOf(stamped))
    }

    suspend fun updateTrackArtwork(trackId: String, artworkUri: String): TrackMetadataUpdateResult {
        val dao = database.trackDao()
        val current = dao.getTrackById(trackId)
            ?: return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        val trimmed = artworkUri.trim().takeIf { it.isNotBlank() }
            ?: return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        val updated = current.copy(
            artworkUri = trimmed,
            metadataEditedAtEpochMs = System.currentTimeMillis(),
        ).withFingerprint()
        val fields = try {
            fieldsForWrite(updated, artworkUri = trimmed)
        } catch (_: EmbeddedArtworkEncodingException) {
            return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        }
        if (!current.hasSameUserMetadata(updated)) {
            dao.upsertBatchWithFts(listOf(updated))
            rebuildSummariesIfNeeded(dao, current.toSummaryKeySet() + updated.toSummaryKeySet())
        }
        val fileWrite = writeEmbeddedTags(updated, fields)
        persistWrittenFileStats(dao, updated, fileWrite)
        return TrackMetadataUpdateResult(indexUpdated = true, fileWrite = fileWrite)
    }

    suspend fun writeEmbeddedLyrics(trackId: String, lyricsText: String): TrackMetadataUpdateResult {
        val dao = database.trackDao()
        val current = dao.getTrackById(trackId)
            ?: return TrackMetadataUpdateResult(false, EmbeddedTagWriteResult.Failed)
        val fields = fieldsForWrite(current, lyricsText = lyricsText)
        val fileWrite = writeEmbeddedTags(current, fields)
        persistWrittenFileStats(dao, current, fileWrite)
        return TrackMetadataUpdateResult(indexUpdated = true, fileWrite = fileWrite)
    }

    private fun fieldsForWrite(
        track: LibraryTrackEntity,
        lyricsText: String? = null,
        artworkUri: String? = null,
    ): AudioTagFields =
        tagWriter?.fieldsForWrite(track, lyricsText, artworkUri)
            ?: track.toAudioTagFields().copy(lyrics = lyricsText)

    suspend fun collectionTracksForPlayback(
        origin: app.echo.android.model.library.LibraryPlaybackOrigin,
        anchorId: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> {
        val dao = database.trackDao()
        if (origin is app.echo.android.model.library.LibraryPlaybackOrigin.Playlist) {
            val order = observePlaylistOrder(origin.playlistId).first()
            if (FilePlaylistStore.owns(origin.playlistId)) {
                val rows = filePlaylists.read(origin.playlistId, order)
                return filePlaylistPlaybackWindow(rows, anchorId, limit)
            }
            val first = dao.queryTracks(playlistTrackQuery(origin.playlistId, order, limit))
            return if (first.any { it.id == anchorId }) first
                else dao.queryTracks(playlistTrackQuery(origin.playlistId, order, limit, anchorId))
        }
        val first = dao.getAlbumTracksForPlayback(LibraryCollectionPlaybackQuery.build(origin, null, limit))
        if (first.any { it.id == anchorId }) return first
        return dao.getAlbumTracksForPlayback(LibraryCollectionPlaybackQuery.build(origin, anchorId, limit))
    }

    suspend fun albumTracksForPlayback(
        albumKey: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> {
        val safeLimit = limit.coerceAtLeast(1)
        val remoteAlbum = RemoteAlbumKey.parse(albumKey)
        return if (remoteAlbum == null) {
            database.trackDao().getAlbumTracksForPlayback(albumPlaybackQuery(albumKey, safeLimit))
        } else {
            database.trackDao().getAlbumTracksForPlayback(
                remoteAlbumPlaybackQuery(
                    source = remoteAlbum.source,
                    albumKey = remoteAlbum.albumKey,
                    limit = safeLimit,
                ),
            )
        }
    }

    suspend fun artistTracksForPlayback(
        artistKey: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> =
        database.trackDao().getArtistTracksForPlayback(artistPlaybackQuery(artistKey, limit.coerceAtLeast(1)))

    suspend fun genreTracksForPlayback(
        genreKey: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> =
        database.trackDao().getTracksByGenre(genreKey, limit.coerceAtLeast(1))

    suspend fun composerTracksForPlayback(
        composerKey: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> =
        database.trackDao().getTracksByComposer(composerKey, limit.coerceAtLeast(1))

    suspend fun folderTracksForPlayback(
        folderKey: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> =
        database.trackDao().getTracksByFolderForPlayback(folderKey, limit.coerceAtLeast(1))

    suspend fun playlistTracksForPlayback(
        playlistId: String,
        limit: Int = AGGREGATION_QUEUE_LIMIT,
    ): List<LibraryTrackEntity> {
        val order = observePlaylistOrder(playlistId).first()
        if (FilePlaylistStore.owns(playlistId)) return filePlaylists.read(playlistId, order).take(limit.coerceAtLeast(1))
        return database.trackDao().queryTracks(playlistTrackQuery(playlistId, order, limit.coerceAtLeast(1)))
    }

    suspend fun backfillMissingSampleRates(
        limit: Int = SAMPLE_RATE_BACKFILL_LIMIT,
    ): Int = withContext(LibraryScanDispatchers.Limited) {
        val dao = database.trackDao()
        val missing = dao.getTracksMissingSampleRate(limit.coerceAtLeast(1))
        if (missing.isEmpty()) return@withContext 0
        val updated = ArrayList<LibraryTrackEntity>(missing.size)
        for (track in missing) {
            coroutineContext.ensureActive()
            val rate = scanner.readSampleRateHz(track.contentUri) ?: continue
            if (rate == track.sampleRateHz) continue
            updated += track.copy(sampleRateHz = rate).withFingerprint()
        }
        if (updated.isEmpty()) return@withContext 0
        updated.chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.upsertBatchWithFts(chunk)
            yield()
        }
        updated.size
    }

    fun refreshMediaStoreSnapshot(
        relativePathPrefix: String? = null,
        batchSize: Int = SCAN_BATCH_SIZE,
        skipSampleRateRead: Boolean = false,
        options: LibraryScanOptions = LibraryScanOptions(),
        removeExcludedFromLibrary: Boolean = true,
    ): Flow<LibraryScanProgress> = flow {
        val dao = database.trackDao()
        val rejectedFiles = scanner.rejectedFileCache
        val source = LibrarySource.MediaStore.id
        val normalizedRelativePath = normalizeRelativePathPrefix(relativePathPrefix)
        val relativePathLike = normalizedRelativePath?.let { "${escapeSqlLikeArgument(it)}%" }
        val cueScanMarker = EmbeddedCueScanMarker(appContext.filesDir, "$source:$normalizedRelativePath:$options")
        val cueCache = CueScanCache.scoped(appContext.cacheDir, "$source:$normalizedRelativePath:$options:sampleRate=${!skipSampleRateRead}")
        val retryIds = HashSet<String>()
        val refreshCueMetadata = !cueScanMarker.isComplete()
        val scanRunId = System.currentTimeMillis()
        var progress = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        var insertedCount = 0
        var updatedCount = 0
        var skippedCount = 0
        val skipReport = ScanSkipReport()
        var scannedCount = 0
        var totalCount: Int? = null
        var lastProgressEmitCount = 0
        var lastProgressEmitAtMs = 0L
        var unmatchedCueCount = 0
        val changedGroupingFolders = HashSet<String>()

        suspend fun emitProgress(
            phase: LibraryScanPhase = progress.phase,
            currentTitle: String? = progress.currentTitle,
            deletedCount: Int = progress.deletedCount,
            error: String? = null,
            isCompleted: Boolean = false,
        ) {
            progress = LibraryScanProgress(
                phase = phase,
                scannedCount = scannedCount,
                insertedCount = insertedCount,
                skippedCount = skippedCount,
                skipReasons = skipReport.counts(), skippedSamples = skipReport.samples(),
                updatedCount = updatedCount,
                deletedCount = deletedCount,
                totalCount = totalCount,
                currentTitle = currentTitle,
                error = error,
                unmatchedCueCount = unmatchedCueCount,
                isCompleted = isCompleted,
            )
            emit(progress)
        }

        try {
            emitProgress()
            coroutineContext.ensureActive()

            emitProgress(phase = LibraryScanPhase.Diffing)
            val existingFingerprints = if (relativePathLike == null) {
                dao.getExistingMediaStoreFingerprints(source)
            } else {
                dao.getExistingMediaStoreFingerprintsInRelativePath(source, relativePathLike)
            }
                .associateBy(TrackFingerprint::id)
            val importedScanIds = importedLocalScanIds(existingFingerprints.keys)
            emitProgress(phase = LibraryScanPhase.QueryingMediaStore)
            val editedTracks = if (relativePathLike == null) {
                dao.getMetadataEditedTracks(source)
            } else {
                dao.getMetadataEditedTracksInRelativePath(source, relativePathLike)
            }.associateBy(LibraryTrackEntity::id)
            val documentFingerprints = dao.getDocumentFingerprints()
            val changedFingerprints = mutableMapOf<String, TrackFingerprint>()
            val seenIds = HashSet<String>(existingFingerprints.size)
            val scanOutcome = scanner.scanAudio(
                batchSize = batchSize,
                relativePathPrefix = normalizedRelativePath,
                existingTracks = existingFingerprints,
                readSampleRate = !skipSampleRateRead,
                refreshCueMetadata = refreshCueMetadata,
                cueCache = cueCache,
                onRetryIds = { ids -> retryIds.addAll(ids); ids.forEach { skipReport.record(app.echo.android.model.library.LibraryScanSkippedItem(app.echo.android.model.library.LibraryScanSkipReason.ReadFailure, "")) } },
                options = options,
                rejectedFiles = rejectedFiles,
                removeExcludedFromLibrary = removeExcludedFromLibrary,
                onFolderArtwork = { ids, uri -> applyFolderArtwork(ids, uri) },
                onSkipped = { skippedCount++ },
                onSkippedDetail = skipReport::record,
                onTotalCount = { count ->
                    totalCount = count
                    emitProgress(phase = LibraryScanPhase.QueryingMediaStore)
                },
                // 增量扫描中未变的行不再走全列拉取,只上报 id 供删除检测
                onUnchangedIds = { ids -> seenIds.addAll(ids) },
                onProgress = { count, currentTrack ->
                    scannedCount = count
                    val now = System.currentTimeMillis()
                    if (
                        LibraryScanPolicy.shouldEmitScanProgress(
                            scannedCount = count,
                            lastEmittedCount = lastProgressEmitCount,
                            elapsedSinceEmitMs = now - lastProgressEmitAtMs,
                        )
                    ) {
                        lastProgressEmitCount = count
                        lastProgressEmitAtMs = now
                        emitProgress(
                            phase = LibraryScanPhase.QueryingMediaStore,
                            currentTitle = currentTrack?.title,
                        )
                    }
                },
                onBatch = { batch ->
                    coroutineContext.ensureActive()
                    seenIds.addAll(batch.map { it.id })
                    val recovered = retainMetadataOnFailedReads(dao, batch)
                    val accepted = filterLocalScanBatch(recovered, importedScanIds, options) { row, reason -> skipReport.record(app.echo.android.model.library.LibraryScanSkippedItem(reason, row.fileName ?: row.title, row.relativePath)) }
                    skippedCount += batch.size - accepted.size
                    val classified = classifyScanBatch(
                        batch = accepted,
                        existingFingerprints = existingFingerprints,
                        editedTracks = editedTracks,
                        scanRunId = scanRunId,
                    )
                    seenIds.addAll(classified.seenIds)
                    emitProgress(phase = LibraryScanPhase.WritingDatabase)
                    writeClassifiedScanBatch(dao, classified)
                    if (documentFingerprints.isNotEmpty()) (classified.inserts + classified.updates).forEach { track ->
                        changedFingerprints[track.id] = TrackFingerprint(track.id, track.contentUri, track.sampleRateHz,
                            track.fingerprint, track.sizeBytes, track.dateModifiedSeconds, track.relativePath, track.durationMs, track.fileName)
                    }
                    insertedCount += classified.inserts.size
                    updatedCount += classified.updates.size
                    changedGroupingFolders += LibraryAlbumGrouping.groupingFolders(
                        (classified.inserts + classified.updates).flatMap {
                            listOf(it.relativePath, existingFingerprints[it.id]?.relativePath)
                        },
                    )
                    lastProgressEmitCount = scannedCount
                    lastProgressEmitAtMs = System.currentTimeMillis()
                    emitProgress(phase = LibraryScanPhase.QueryingMediaStore)
                    yield()
                },
            )
            scannedCount = scanOutcome.scannedCount
            unmatchedCueCount = scanOutcome.unmatchedCueCount
            val liveIds = HashSet<String>(existingFingerprints.size + seenIds.size)
            liveIds.addAll(existingFingerprints.keys)
            liveIds.addAll(seenIds)
            // SAF rows are still live while MediaStore finishes indexing the same files.
            // They must participate in reconciliation even on the first MediaStore scan.
            liveIds.addAll(documentFingerprints.map { it.id })
            coroutineContext.ensureActive()
            collapseIndexedDuplicates(dao, scanOutcome.fileIdentities, liveIds, seenIds)
            mergeDuplicateAliases(
                dao,
                LibraryScanPolicy.baseRowsSupersededByCue(seenIds, liveIds) +
                    LibraryScanPolicy.cueRowsSupersededByWholeFiles(seenIds, liveIds),
                liveIds,
                seenIds,
            )
            if (scanOutcome.querySucceeded) {
                reconcileLocalDuplicates(
                    dao = dao,
                    documents = documentFingerprints,
                    snapshots = existingFingerprints.values.asSequence()
                        .filter { it.id in seenIds && it.id !in changedFingerprints } +
                        changedFingerprints.values.asSequence(),
                    liveIds = liveIds,
                    seenIds = seenIds,
                )
            }

            emitProgress(phase = LibraryScanPhase.CleaningRemoved)
            val completeness = LibraryScanCompleteness(
                querySucceeded = scanOutcome.querySucceeded,
                scannedCount = scannedCount,
                existingCount = existingFingerprints.size,
                confirmedEmpty = scanOutcome.querySucceeded,
            )
            val deletion = deleteMissingIfComplete(
                dao = dao,
                completeness = completeness,
                missingIds = {
                    val existingRows = if (relativePathLike == null) {
                        dao.getIdPathsFromSource(source)
                    } else {
                        dao.getIdPathsFromRelativePath(source, relativePathLike)
                    }
                    // 只允许删"本次完整扫过的卷"里的行:SD 卡未挂载或该卷查询失败时,
                    // 其曲目保持原样,防止整卷误删(连带用户元数据编辑丢失)
                    val candidateIds = existingRows
                        .filter { LibraryScanPolicy.isMediaStoreNativeId(it.id) }
                        .filter {
                            LibraryScanPolicy.isDirectoryCleanupCandidate(
                                relativePath = it.relativePath,
                                options = options,
                                removeExcludedFromLibrary = removeExcludedFromLibrary,
                                fileName = existingFingerprints[it.id]?.fileName,
                            )
                        }
                        .filter {
                            LibraryScanPolicy.mediaStoreRowWithinVolumeScopes(
                                relativePath = it.relativePath,
                                scopes = scanOutcome.completeVolumeScopes,
                            )
                        }
                        .map { it.id }
                    val missing = LibraryScanPolicy.unseenIds(candidateIds, seenIds)
                    changedGroupingFolders += LibraryAlbumGrouping.groupingFolders(
                        missing.map { id -> existingFingerprints[id]?.relativePath },
                    )
                    missing
                },
            )
            if (scanOutcome.querySucceeded) {
                albumGroupingMaintenance.reconcileFolders(changedGroupingFolders)
            }
            scanner.pruneLocalArtwork(dao)
            existingFingerprints.keys.forEach { if (it !in seenIds) retryIds.add(it) }
            retryIds.asSequence().chunked(500).forEach { dao.markScanMetadataRetry(it) }
            cueCache.flush()
            cueScanMarker.complete()
            emitProgress(
                phase = if (scanOutcome.querySucceeded) LibraryScanPhase.Completed else LibraryScanPhase.Error,
                error = if (scanOutcome.failedReadCount > 0 || !scanOutcome.querySucceeded) {
                    text(R.string.library_scan_partial)
                } else {
                    null
                },
                currentTitle = null,
                deletedCount = deletion.deletedCount,
                isCompleted = true,
            )
        } catch (error: CancellationException) {
            emitProgress(
                phase = LibraryScanPhase.Cancelled,
                currentTitle = null,
                isCompleted = true,
            )
            throw error
        } catch (error: Throwable) {
            emitProgress(
                phase = LibraryScanPhase.Error,
                currentTitle = null,
                error = error.message ?: text(R.string.library_scan_failed),
                isCompleted = true,
            )
        } finally {
            rejectedFiles.flush()
        }
    }.flowOn(LibraryScanDispatchers.Limited)

    fun refreshDocumentTreeSnapshot(
        treeUri: android.net.Uri,
        relativePathPrefix: String,
        batchSize: Int = DOCUMENT_TREE_SCAN_BATCH_SIZE,
        skipSampleRateRead: Boolean = false,
        options: LibraryScanOptions = LibraryScanOptions(),
        removeExcludedFromLibrary: Boolean = true,
        reuseDirectoryListings: Boolean = false,
        forceMetadataRead: Boolean = false,
    ): Flow<LibraryScanProgress> = flow {
        val dao = database.trackDao()
        val rejectedFiles = scanner.rejectedFileCache
        val source = LibraryScanPolicy.SafSourceId
        val normalizedRelativePath = normalizeRelativePathPrefix(relativePathPrefix)
            ?: error("Document tree scan requires a relative path")
        val relativePathLike = "${escapeSqlLikeArgument(normalizedRelativePath)}%"
        val cueScanMarker = EmbeddedCueScanMarker(appContext.filesDir, "$source:$treeUri:$normalizedRelativePath:$options")
        val cueCache = CueScanCache.scoped(appContext.cacheDir, "$source:$treeUri:$normalizedRelativePath:$options:sampleRate=${!skipSampleRateRead}")
        val retryIds = HashSet<String>()
        val refreshCueMetadata = !cueScanMarker.isComplete()
        val scanRunId = System.currentTimeMillis()
        var progress = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        var insertedCount = 0
        var updatedCount = 0
        var skippedCount = 0
        val skipReport = ScanSkipReport()
        var scannedCount = 0
        var deletedCount = 0
        var lastProgressEmitCount = 0
        var lastProgressEmitAtMs = 0L
        var unmatchedCueCount = 0
        val changedGroupingFolders = HashSet<String>()

        suspend fun emitProgress(
            phase: LibraryScanPhase = progress.phase,
            currentTitle: String? = progress.currentTitle,
            error: String? = null,
            isCompleted: Boolean = false,
        ) {
            progress = LibraryScanProgress(
                phase = phase,
                scannedCount = scannedCount,
                insertedCount = insertedCount,
                skippedCount = skippedCount,
                skipReasons = skipReport.counts(), skippedSamples = skipReport.samples(),
                updatedCount = updatedCount,
                deletedCount = deletedCount,
                totalCount = null,
                currentTitle = currentTitle,
                error = error,
                unmatchedCueCount = unmatchedCueCount,
                isCompleted = isCompleted,
            )
            emit(progress)
        }

        try {
            emitProgress()
            coroutineContext.ensureActive()

            emitProgress(phase = LibraryScanPhase.Diffing)
            val existingFingerprints = (
                dao.getExistingMediaStoreFingerprintsInRelativePath(
                    source = LibrarySource.MediaStore.id,
                    relativePathLike = relativePathLike,
                ) +
                    dao.getExistingMediaStoreFingerprintsInRelativePath(
                        source = source,
                        relativePathLike = relativePathLike,
                    )
                ).associateBy(TrackFingerprint::id)
            val importedScanIds = importedLocalScanIds(existingFingerprints.keys)
            val editedTracks = (
                dao.getMetadataEditedTracksInRelativePath(
                    source = LibrarySource.MediaStore.id,
                    relativePathLike = relativePathLike,
                ) +
                    dao.getMetadataEditedTracksInRelativePath(
                        source = source,
                        relativePathLike = relativePathLike,
                    )
                ).associateBy(LibraryTrackEntity::id)
            val duplicateAliases = LinkedHashMap<String, String>()
            val seenIds = HashSet<String>(existingFingerprints.size)
            val unresolvedMediaStoreIds = HashSet<String>()
            val mediaStoreDuplicateKeys = scanner.documentTreeDuplicateKeys(existingFingerprints.values, readMetadata = false) {
                unresolvedMediaStoreIds.addAll(it)
            }

            emitProgress(phase = LibraryScanPhase.QueryingMediaStore)
            val scanOutcome = documentTreeScanner.scanAudioTree(
                treeUri = treeUri,
                relativePathPrefix = normalizedRelativePath,
                batchSize = batchSize,
                existingTracks = existingFingerprints,
                mediaStoreDuplicateKeys = mediaStoreDuplicateKeys,
                readSampleRate = !skipSampleRateRead,
                refreshCueMetadata = refreshCueMetadata,
                cueCache = cueCache,
                onRetryIds = { ids -> retryIds.addAll(ids); ids.forEach { skipReport.record(app.echo.android.model.library.LibraryScanSkippedItem(app.echo.android.model.library.LibraryScanSkipReason.ReadFailure, "")) } },
                options = options,
                rejectedFiles = rejectedFiles,
                onSkipped = { skippedCount++ },
                onSkippedDetail = skipReport::record,
                onUnchangedIds = { ids -> seenIds.addAll(ids) },
                listings = documentListings,
                reuseDirectoryListings = reuseDirectoryListings && !forceMetadataRead,
                forceMetadataRead = forceMetadataRead,
                persistArtwork = scanner::persistLocalArtwork,
                onFolderArtwork = { ids, uri -> applyFolderArtwork(ids, uri) },
                onDuplicate = { oldId, targetId ->
                    if (oldId in existingFingerprints) duplicateAliases[oldId] = targetId
                },
                onProgress = { count, currentTrack ->
                    scannedCount = count
                    val now = System.currentTimeMillis()
                    if (
                        LibraryScanPolicy.shouldEmitScanProgress(
                            scannedCount = count,
                            lastEmittedCount = lastProgressEmitCount,
                            elapsedSinceEmitMs = now - lastProgressEmitAtMs,
                        )
                    ) {
                        lastProgressEmitCount = count
                        lastProgressEmitAtMs = now
                        emitProgress(
                            phase = LibraryScanPhase.QueryingMediaStore,
                            currentTitle = currentTrack?.title,
                        )
                    }
                },
                onBatch = { batch ->
                    coroutineContext.ensureActive()
                    seenIds.addAll(batch.map { it.id })
                    val recovered = retainMetadataOnFailedReads(dao, batch)
                    val accepted = filterLocalScanBatch(recovered, importedScanIds, options) { row, reason -> skipReport.record(app.echo.android.model.library.LibraryScanSkippedItem(reason, row.fileName ?: row.title, row.relativePath)) }
                    skippedCount += batch.size - accepted.size
                    val classified = classifyScanBatch(
                        batch = accepted,
                        existingFingerprints = existingFingerprints,
                        editedTracks = editedTracks,
                        scanRunId = scanRunId,
                    )
                    seenIds.addAll(classified.seenIds)
                    emitProgress(phase = LibraryScanPhase.WritingDatabase)
                    writeClassifiedScanBatch(dao, classified)
                    insertedCount += classified.inserts.size
                    updatedCount += classified.updates.size
                    changedGroupingFolders += LibraryAlbumGrouping.groupingFolders(
                        (classified.inserts + classified.updates).flatMap {
                            listOf(it.relativePath, existingFingerprints[it.id]?.relativePath)
                        },
                    )
                    lastProgressEmitCount = scannedCount
                    lastProgressEmitAtMs = System.currentTimeMillis()
                    emitProgress(phase = LibraryScanPhase.QueryingMediaStore)
                    yield()
                },
            )
            scannedCount = scanOutcome.scannedCount
            unmatchedCueCount = scanOutcome.unmatchedCueCount
            val liveIds = HashSet<String>(existingFingerprints.size + seenIds.size)
            liveIds.addAll(existingFingerprints.keys)
            liveIds.addAll(seenIds)
            coroutineContext.ensureActive()
            mergeDuplicateAliases(dao, duplicateAliases.map { it.toPair() }, liveIds, seenIds)
            mergeDuplicateAliases(
                dao,
                LibraryScanPolicy.baseRowsSupersededByCue(seenIds, liveIds) +
                    LibraryScanPolicy.cueRowsSupersededByWholeFiles(seenIds, liveIds),
                liveIds,
                seenIds,
            )

            emitProgress(phase = LibraryScanPhase.CleaningRemoved, currentTitle = null)
            val deletion = deleteMissingIfComplete(
                dao = dao,
                completeness = LibraryScanCompleteness(
                    querySucceeded = scanOutcome.querySucceeded,
                    scannedCount = scannedCount,
                    existingCount = existingFingerprints.size,
                    confirmedEmpty = scanOutcome.querySucceeded,
                ),
                missingIds = {
                    val missing = LibraryScanPolicy.unseenIds(
                        existingFingerprints.keys.filter {
                            (LibraryScanPolicy.isSafTrackId(it) || LibraryScanPolicy.isMediaStoreNativeId(it)) &&
                                // A fully listed empty tree proves absence; otherwise unknown identities stay safe.
                                (scannedCount == 0 || it !in unresolvedMediaStoreIds) &&
                                LibraryScanPolicy.isDirectoryCleanupCandidate(
                                    relativePath = existingFingerprints[it]?.relativePath,
                                    options = options,
                                    removeExcludedFromLibrary = removeExcludedFromLibrary,
                                    fileName = existingFingerprints[it]?.fileName,
                                )
                        },
                        seenIds,
                    )
                    changedGroupingFolders += LibraryAlbumGrouping.groupingFolders(
                        missing.map { id -> existingFingerprints[id]?.relativePath },
                    )
                    missing
                },
            )
            deletedCount = deletion.deletedCount
            if (scanOutcome.querySucceeded) {
                albumGroupingMaintenance.reconcileFolders(changedGroupingFolders)
            }
            scanner.pruneLocalArtwork(dao)
            existingFingerprints.keys.forEach { if (it !in seenIds) retryIds.add(it) }
            retryIds.asSequence().chunked(500).forEach { dao.markScanMetadataRetry(it) }
            cueCache.flush()
            cueScanMarker.complete()
            emitProgress(
                phase = if (scanOutcome.querySucceeded) LibraryScanPhase.Completed else LibraryScanPhase.Error,
                error = when {
                    !scanOutcome.querySucceeded -> text(
                        R.string.library_scan_partial_count,
                        scanOutcome.failedReadCount,
                    )
                    scanOutcome.failedReadCount > 0 -> text(
                        R.string.library_scan_metadata_retry,
                        scanOutcome.failedReadCount,
                    )
                    else -> null
                },
                currentTitle = null,
                isCompleted = true,
            )
        } catch (error: CancellationException) {
            emitProgress(
                phase = LibraryScanPhase.Cancelled,
                currentTitle = null,
                isCompleted = true,
            )
            throw error
        } catch (error: Throwable) {
            emitProgress(
                phase = LibraryScanPhase.Error,
                currentTitle = null,
                error = error.message ?: "Document tree scan failed",
                isCompleted = true,
            )
        } finally {
            rejectedFiles.flush()
            documentListings.flush()
        }
    }.flowOn(LibraryScanDispatchers.Limited)

    fun refreshSubsonicSnapshot(
        endpoint: SubsonicEndpoint,
        batchSize: Int = SCAN_BATCH_SIZE,
        onResolved: (suspend (SubsonicEndpoint) -> Unit)? = null,
    ): Flow<LibraryScanProgress> = flow {
        val resolved = when {
            zspaceMappedPort(endpoint) != null ->
                resolveSubsonicEndpoint(endpoint, appContext, cancellationJob = coroutineContext[kotlinx.coroutines.Job])
            isSubsonicLoopbackTunnel(endpoint) ->
                resolveSubsonicEndpoint(
                    endpoint,
                    appContext,
                    fallbacks = nearbyLoopbackTunnelEndpoints(endpoint),
                    cancellationJob = coroutineContext[kotlinx.coroutines.Job],
                )
            else -> endpoint
        }
        onResolved?.invoke(resolved)
        val client = SubsonicClient(resolved, appContext = appContext, cancellationJob = coroutineContext[kotlinx.coroutines.Job])
        val dao = database.trackDao()
        val source = resolved.sourceId
        val scanRunId = System.currentTimeMillis()
        var progress = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        var insertedCount = 0
        var updatedCount = 0
        var scannedCount = 0
        var totalCount: Int? = null
        var deletedCount = 0
        val changedSummaries = LibrarySummaryKeyAccumulator()

        suspend fun emitProgress(
            phase: LibraryScanPhase = progress.phase,
            currentTitle: String? = progress.currentTitle,
            error: String? = null,
            isCompleted: Boolean = false,
        ) {
            progress = LibraryScanProgress(
                phase = phase,
                scannedCount = scannedCount,
                insertedCount = insertedCount,
                updatedCount = updatedCount,
                deletedCount = deletedCount,
                totalCount = totalCount,
                currentTitle = currentTitle,
                error = error,
                isCompleted = isCompleted,
            )
            emit(progress)
        }

        try {
            emitProgress()
            coroutineContext.ensureActive()

            emitProgress(
                phase = LibraryScanPhase.Diffing,
                currentTitle = text(R.string.library_remote_reading_index),
            )
            val existingFingerprints = dao.getExistingMediaStoreFingerprints(source)
                .associateBy(TrackFingerprint::id)
            val editedTracks = dao.getMetadataEditedTracks(source).associateBy(LibraryTrackEntity::id)
            val seenIds = HashSet<String>(existingFingerprints.size)

            emitProgress(
                phase = LibraryScanPhase.QueryingMediaStore,
                currentTitle = text(R.string.library_remote_connecting_subsonic),
            )
            withContext(LibraryScanDispatchers.Remote) {
                client.ping()
            }
            val albums = withContext(LibraryScanDispatchers.Remote) { client.fetchAlbums() }
            var incompleteSync = false
            var bulkSongCount = 0
            var bulkSucceeded = false
            val metadata = SubsonicSongMetadata(albums)
            val ingestedIds = HashSet<String>()
            var expectedSongCount = albums.sumOf { it.songCount.coerceAtLeast(0) }
            totalCount = expectedSongCount.takeIf { it > 0 } ?: albums.size
            emitProgress(
                phase = LibraryScanPhase.QueryingMediaStore,
                currentTitle = text(R.string.library_remote_found_albums, albums.size),
            )

            val pending = ArrayList<LibraryTrackEntity>(batchSize)
            suspend fun flushPending(title: String?) {
                if (pending.isEmpty()) return
                val written = writeRemoteBatch(dao, pending, existingFingerprints, editedTracks)
                insertedCount += written.insertedCount
                updatedCount += written.updatedCount
                seenIds.addAll(written.seenIds)
                rebuildSummariesIfNeeded(dao, written.summaryKeys)
                pending.clear()
                emitProgress(phase = LibraryScanPhase.WritingDatabase, currentTitle = title)
                yield()
            }

            suspend fun ingestSongs(songs: List<SubsonicSong>, title: String?) {
                for (song in metadata.enrichMissingCovers(client, songs)) {
                    coroutineContext.ensureActive()
                    if (song.id.isBlank() || !ingestedIds.add(song.id)) continue
                    scannedCount += 1
                    if (totalCount != null && scannedCount > totalCount!!) totalCount = scannedCount
                    pending += song.toLibraryTrackEntity(resolved, scanRunId)
                    if (pending.size >= batchSize) {
                        flushPending(title)
                    }
                }
            }

            try {
                val received = client.forEachSongPage { songs ->
                    check(songs.any { it.id !in ingestedIds }) { "Subsonic song pagination repeated entries" }
                    ingestSongs(songs, "search3")
                }
                bulkSongCount = ingestedIds.size
                bulkSucceeded = received == bulkSongCount
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) {
                EchoErrorLog.record(EchoErrorSource.Library, "Subsonic bulk sync fell back to albums", throwable = error)
            }
            val usedSearch3 = bulkSucceeded && bulkSongCount >= expectedSongCount && (bulkSongCount > 0 || albums.isEmpty())
            if (!usedSearch3) {
                // 回退路径去 N+1:与本地库按 albumKey 比对,未变专辑跳过 getAlbum,
                // 只把其本地曲目标记为 seen(轮换窗口内的照常强刷)
                val localTrackIdsByAlbumKey = dao.getTrackAlbumKeys(source)
                    .groupBy({ it.albumKey }, { it.id })
                var albumBatch = albums
                var albumOffset = albums.size
                val visitedAlbums = albums.mapTo(HashSet()) { it.id }
                while (albumBatch.isNotEmpty()) {
                    val fallbackPlan = SubsonicSyncPolicy.planAlbumFallbackSync(
                        albums = albumBatch,
                        localTrackIdsByAlbumKey = localTrackIdsByAlbumKey,
                        refreshSalt = scanRunId,
                    )
                    if (fallbackPlan.skippedAlbumCount > 0) {
                        seenIds.addAll(fallbackPlan.seenTrackIds)
                        scannedCount += fallbackPlan.skippedTrackCount
                        emitProgress(
                            phase = LibraryScanPhase.QueryingMediaStore,
                            currentTitle = text(R.string.library_remote_skipped_albums, fallbackPlan.skippedAlbumCount),
                        )
                    }
                    for (chunk in fallbackPlan.albumsToFetch.chunked(SubsonicSyncPolicy.AlbumFetchConcurrency)) {
                        coroutineContext.ensureActive()
                        val chunkSongs = coroutineScope {
                            chunk.map { album ->
                                async(LibraryScanDispatchers.Remote) {
                                    val songs = try {
                                        client.fetchAlbumSongs(album)
                                    } catch (cancelled: CancellationException) {
                                        throw cancelled
                                    } catch (_: Throwable) {
                                        null
                                    }
                                    album to songs
                                }
                            }.awaitAll()
                        }
                        for ((album, songs) in chunkSongs) {
                            if (songs == null) {
                                incompleteSync = true
                                val localIds = SubsonicSyncPolicy.localTrackIdsForAlbum(
                                    album,
                                    localTrackIdsByAlbumKey,
                                )
                                seenIds.addAll(localIds)
                                scannedCount += localIds.size
                                continue
                            }
                            metadata.rememberAlbum(album)
                            ingestSongs(songs, album.name)
                        }
                        emitProgress(
                            phase = LibraryScanPhase.QueryingMediaStore,
                            currentTitle = chunk.lastOrNull()?.name,
                        )
                    }
                    // The first index window is bounded; continue the fallback in bounded pages too.
                    if (albums.size < SubsonicClient.MaxAlbumsPerSync) break
                    val next = withContext(LibraryScanDispatchers.Remote) {
                        client.fetchAlbums(maxAlbums = SubsonicClient.AlbumPageSize, startOffset = albumOffset)
                    }
                    if (next.isEmpty()) break
                    check(next.all { visitedAlbums.add(it.id) }) { "Subsonic album pagination repeated entries" }
                    albumOffset = Math.addExact(albumOffset, next.size)
                    expectedSongCount += next.sumOf { it.songCount.coerceAtLeast(0) }
                    totalCount = expectedSongCount.coerceAtLeast(scannedCount)
                    albumBatch = next
                }
            }
            flushPending(title = null)
            if (!syncSubsonicPlaylists(resolved, client, source) { ids -> seenIds.addAll(ids) }) incompleteSync = true

            incompleteSync = incompleteSync || metadata.failedAlbumLookups > 0
            emitProgress(phase = LibraryScanPhase.CleaningRemoved, currentTitle = null)
            val deletion = deleteMissingIfComplete(
                dao = dao,
                completeness = LibraryScanCompleteness(
                    querySucceeded = true,
                    scannedCount = scannedCount,
                    existingCount = existingFingerprints.size,
                    confirmedEmpty = bulkSucceeded && bulkSongCount == 0 && albums.isEmpty() && !incompleteSync,
                    hitVisitCap = incompleteSync ||
                        !SubsonicSyncPolicy.shouldAuthorizeMissingRowDeletion(
                            usedSearch3 = usedSearch3,
                            expectedSongCount = expectedSongCount,
                            bulkSongCount = bulkSongCount,
                            existingRemoteCount = existingFingerprints.size,
                            hitVisitCap = false,
                            bulkExhausted = bulkSucceeded,
                        ),
                ),
                missingIds = { LibraryScanPolicy.unseenIds(existingFingerprints.keys, seenIds) },
            )
            deletedCount = deletion.deletedCount
            changedSummaries.add(deletion.summaryKeys)
            rebuildSummariesIfNeeded(dao, changedSummaries.build())
            try {
                SubsonicUserLibrary(database, appContext).syncFavorites(resolved)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) {
                incompleteSync = true
                EchoErrorLog.record(EchoErrorSource.Library, "Navidrome favorites sync failed.", throwable = error)
            }
            emitProgress(phase = if (incompleteSync) LibraryScanPhase.Error else LibraryScanPhase.Completed,
                currentTitle = null, error = if (incompleteSync) text(R.string.library_remote_scan_partial) else null, isCompleted = true)
        } catch (error: CancellationException) {
            emitProgress(phase = LibraryScanPhase.Cancelled, currentTitle = null, isCompleted = true)
            throw error
        } catch (error: Throwable) {
            emitProgress(
                phase = LibraryScanPhase.Error,
                currentTitle = null,
                error = error.message ?: text(R.string.library_remote_sync_failed),
                isCompleted = true,
            )
        }
    }.flowOn(LibraryScanDispatchers.Limited)

    fun refreshWebDavSnapshot(
        endpoint: WebDavEndpoint,
        batchSize: Int = SCAN_BATCH_SIZE,
    ): Flow<LibraryScanProgress> {
        val client = WebDavClient(endpoint)
        val scanRunId = System.currentTimeMillis()
        return refreshRemoteFileSnapshot(
            source = endpoint.sourceId,
            readingIndexText = text(R.string.library_webdav_reading_index),
            scanningText = text(R.string.library_webdav_scanning),
            failedText = text(R.string.library_webdav_sync_failed),
            batchSize = batchSize,
            fileTagReader = RemoteFileTagReader(endpoint, SharedWebDavHttpClient),
        ) { onTrack ->
            client.scanAudioFiles { file -> onTrack(file.toLibraryTrackEntity(endpoint, scanRunId)) }
        }
    }

    fun refreshSmbSnapshot(
        endpoint: EchoSmbEndpoint,
        batchSize: Int = SCAN_BATCH_SIZE,
    ): Flow<LibraryScanProgress> {
        val scanner = EchoSmbScanner()
        val scanRunId = System.currentTimeMillis()
        return refreshRemoteFileSnapshot(
            source = endpoint.sourceId,
            readingIndexText = text(R.string.library_smb_reading_index),
            scanningText = text(R.string.library_smb_scanning),
            failedText = text(R.string.library_smb_sync_failed),
            batchSize = batchSize,
            fileTagReader = RemoteFileTagReader(),
        ) { onTrack ->
            scanner.scanAudio(endpoint) { file -> onTrack(file.toLibraryTrackEntity(endpoint, scanRunId)) }
        }
    }

    /**
     * 文件型远程来源（WebDAV、SMB）的同步：逐个接收扫描到的文件、分批写库、
     * 扫描完整时删除已消失的曲目。[scan] 负责遍历，把每个文件转成曲目交给回调。
     */
    private fun refreshRemoteFileSnapshot(
        source: String,
        readingIndexText: String,
        scanningText: String,
        failedText: String,
        batchSize: Int,
        fileTagReader: RemoteFileTagReader,
        scan: suspend (onTrack: suspend (LibraryTrackEntity) -> Unit) -> RemoteSyncVisit,
    ): Flow<LibraryScanProgress> = flow {
        val dao = database.trackDao()
        var progress = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        var insertedCount = 0
        var updatedCount = 0
        var scannedCount = 0
        var deletedCount = 0
        var lastProgressEmitCount = 0
        var lastProgressEmitAtMs = 0L
        val changedSummaries = LibrarySummaryKeyAccumulator()
        val pending = ArrayList<LibraryTrackEntity>(batchSize)

        val scanContext = coroutineContext
        val tagScan = RemoteFileTagScan(appContext.filesDir, source,
            reader = { track -> fileTagReader.read(track) { scanContext.ensureActive() } },
            persistArtwork = scanner::persistLocalArtwork,
            persistLyrics = embeddedLyricsStore::store,
        )
        val remoteCueMarker = EmbeddedCueScanMarker(appContext.filesDir, "remote:$source")
        val remoteCueCache = CueScanCache.scoped(appContext.cacheDir, "remote:$source")
        val remoteCues = RemoteCueScan(refreshEmbedded = !remoteCueMarker.isComplete(), cache = remoteCueCache)

        suspend fun emitProgress(
            phase: LibraryScanPhase = progress.phase,
            currentTitle: String? = progress.currentTitle,
            error: String? = null,
            isCompleted: Boolean = false,
        ) {
            progress = LibraryScanProgress(
                phase = phase,
                scannedCount = scannedCount,
                insertedCount = insertedCount,
                updatedCount = updatedCount,
                deletedCount = deletedCount,
                currentTitle = currentTitle,
                error = error,
                isCompleted = isCompleted,
            )
            emit(progress)
        }

        try {
            emitProgress()
            coroutineContext.ensureActive()
            emitProgress(
                phase = LibraryScanPhase.Diffing,
                currentTitle = readingIndexText,
            )
            val existingFingerprints = dao.getExistingMediaStoreFingerprints(source)
                .associateBy(TrackFingerprint::id)
            val editedTracks = dao.getMetadataEditedTracks(source).associateBy(LibraryTrackEntity::id)
            val seenIds = HashSet<String>(existingFingerprints.size)

            emitProgress(
                phase = LibraryScanPhase.QueryingMediaStore,
                currentTitle = scanningText,
            )
            val remoteIdsByUri = existingFingerprints.values.groupBy {
                app.echo.android.model.library.CueSheetPolicy.playbackUri(it.contentUri)
            }.mapValues { (_, rows) ->
                rows.map { app.echo.android.model.library.CueSheetPolicy.baseTrackId(it.id) }.distinct().singleOrNull()
            }
            val knownCueSources = LibraryScanPolicy.cueChildrenByBase(existingFingerprints.keys).keys +
                existingFingerprints.values.filter { CueScanState.isWholeFileCue(it.fingerprint) }.map { it.id }
            val visit = scan { track ->
                coroutineContext.ensureActive()
                val indexed = remoteIdsByUri[track.contentUri]?.let { track.copy(id = it) } ?: track
                if (remoteCues.collect(indexed)) return@scan
                scannedCount += 1
                when {
                    indexed.id in knownCueSources -> remoteCues.defer(indexed)
                    tagScan.canReuse(indexed, existingFingerprints[indexed.id]) -> seenIds += indexed.id
                    else -> pending += indexed
                }
                val now = System.currentTimeMillis()
                if (
                    LibraryScanPolicy.shouldEmitScanProgress(
                        scannedCount = scannedCount,
                        lastEmittedCount = lastProgressEmitCount,
                        elapsedSinceEmitMs = now - lastProgressEmitAtMs,
                    )
                ) {
                    lastProgressEmitCount = scannedCount
                    lastProgressEmitAtMs = now
                    emitProgress(
                        phase = LibraryScanPhase.QueryingMediaStore,
                        currentTitle = track.title,
                    )
                }
                if (pending.size >= batchSize) {
                    val written = writeRemoteBatch(dao, pending, existingFingerprints, editedTracks, tagScan::enrich)
                    insertedCount += written.insertedCount
                    updatedCount += written.updatedCount
                    seenIds.addAll(written.seenIds)
                    changedSummaries.add(written.summaryKeys)
                    pending.clear()
                    emitProgress(phase = LibraryScanPhase.WritingDatabase, currentTitle = track.title)
                    yield()
                }
            }
            if (pending.isNotEmpty()) {
                val written = writeRemoteBatch(dao, pending, existingFingerprints, editedTracks, tagScan::enrich)
                insertedCount += written.insertedCount
                updatedCount += written.updatedCount
                seenIds.addAll(written.seenIds)
                changedSummaries.add(written.summaryKeys)
                pending.clear()
            }

            val liveRemoteIds = (existingFingerprints.keys + seenIds).toMutableSet()
            remoteCues.apply(
                existing = existingFingerprints,
                seen = seenIds,
                readCue = { track, reference -> fileTagReader.readCue(track, { scanContext.ensureActive() }, reference) },
                readEmbedded = { track -> fileTagReader.readEmbeddedCue(track) { scanContext.ensureActive() } },
                load = dao::getTracksByIds,
                write = { tracks ->
                    val written = writeRemoteBatch(dao, tracks, existingFingerprints, editedTracks)
                    insertedCount += written.insertedCount
                    updatedCount += written.updatedCount
                    seenIds.addAll(written.seenIds)
                    liveRemoteIds.addAll(written.seenIds)
                    changedSummaries.add(written.summaryKeys)
                },
                merge = { aliases ->
                    aliases.flatMap { listOf(it.first, it.second) }.distinct().chunked(500).forEach { ids ->
                        changedSummaries.add(dao.getTracksByIds(ids).toSummaryKeySet())
                    }
                    mergeDuplicateAliases(dao, aliases, liveRemoteIds, seenIds)
                },
                readSource = { track -> tagScan.enrich(track, null) },
            )
            emitProgress(phase = LibraryScanPhase.CleaningRemoved, currentTitle = null)
            val deletion = deleteMissingIfComplete(
                dao = dao,
                completeness = LibraryScanCompleteness(
                    querySucceeded = true,
                    scannedCount = scannedCount,
                    existingCount = existingFingerprints.size,
                    hitVisitCap = visit.incomplete || remoteCues.incomplete,
                ),
                missingIds = { LibraryScanPolicy.unseenIds(existingFingerprints.keys, seenIds) },
            )
            deletedCount = deletion.deletedCount
            changedSummaries.add(deletion.summaryKeys)
            rebuildSummariesIfNeeded(dao, changedSummaries.build())
            remoteCueCache.flush()
            val remoteRetries = remoteCues.retryIds.toMutableSet()
            existingFingerprints.keys.forEach { if (it !in seenIds) remoteRetries.add(it) }
            remoteRetries.asSequence().chunked(500).forEach { dao.markScanMetadataRetry(it) }
            if (!visit.incomplete && remoteCues.coverageComplete) {
                remoteCueMarker.complete()
                tagScan.complete()
            }
            if (!visit.incomplete && !remoteCues.incomplete) {
                scanner.pruneLocalArtwork(dao)
            }
            emitProgress(
                phase = if (visit.incomplete || remoteCues.incomplete) LibraryScanPhase.Error else LibraryScanPhase.Completed,
                error = if (visit.incomplete || remoteCues.incomplete) text(R.string.library_remote_scan_partial) else null,
                currentTitle = null,
                isCompleted = true,
            )
        } catch (error: CancellationException) {
            emitProgress(phase = LibraryScanPhase.Cancelled, currentTitle = null, isCompleted = true)
            throw error
        } catch (error: Throwable) {
            emitProgress(
                phase = LibraryScanPhase.Error,
                currentTitle = null,
                error = error.message ?: failedText,
                isCompleted = true,
            )
        }
    }.flowOn(LibraryScanDispatchers.Limited)

    suspend fun authenticateJellyfin(endpoint: JellyfinEndpoint): JellyfinEndpoint =
        withContext(LibraryScanDispatchers.Remote) {
            val session = JellyfinClient(endpoint).authenticate()
            endpoint.copy(accessToken = session.accessToken, userId = session.userId)
        }

    fun refreshJellyfinSnapshot(
        endpoint: JellyfinEndpoint,
        batchSize: Int = SCAN_BATCH_SIZE,
        onAuthenticated: ((accessToken: String, userId: String) -> Unit)? = null,
    ): Flow<LibraryScanProgress> = flow {
        val client = JellyfinClient(endpoint)
        val dao = database.trackDao()
        val source = endpoint.sourceId
        val scanRunId = System.currentTimeMillis()
        var progress = LibraryScanProgress(phase = LibraryScanPhase.Preparing)
        var insertedCount = 0
        var updatedCount = 0
        var scannedCount = 0
        var totalCount: Int? = null
        var deletedCount = 0
        val changedSummaries = LibrarySummaryKeyAccumulator()
        val pending = ArrayList<LibraryTrackEntity>(batchSize)

        suspend fun emitProgress(
            phase: LibraryScanPhase = progress.phase,
            currentTitle: String? = progress.currentTitle,
            error: String? = null,
            isCompleted: Boolean = false,
        ) {
            progress = LibraryScanProgress(
                phase = phase,
                scannedCount = scannedCount,
                insertedCount = insertedCount,
                updatedCount = updatedCount,
                deletedCount = deletedCount,
                totalCount = totalCount,
                currentTitle = currentTitle,
                error = error,
                isCompleted = isCompleted,
            )
            emit(progress)
        }

        try {
            emitProgress()
            coroutineContext.ensureActive()
            val existingFingerprints = dao.getExistingMediaStoreFingerprints(source)
                .associateBy(TrackFingerprint::id)
            val editedTracks = dao.getMetadataEditedTracks(source).associateBy(LibraryTrackEntity::id)
            val seenIds = HashSet<String>(existingFingerprints.size)
            emitProgress(
                phase = LibraryScanPhase.QueryingMediaStore,
                currentTitle = text(R.string.library_jellyfin_connecting),
            )
            val session = withContext(LibraryScanDispatchers.Remote) {
                if (endpoint.password.isNotBlank()) {
                    client.authenticate()
                } else {
                    val token = endpoint.accessToken?.trim().orEmpty()
                    val userId = endpoint.userId?.trim().orEmpty()
                    if (token.isNotEmpty() && userId.isNotEmpty()) {
                        JellyfinSession(token, userId)
                    } else {
                        client.authenticate()
                    }
                }
            }
            onAuthenticated?.invoke(session.accessToken, session.userId)
            var startIndex = 0
            var hitCap = false
            while (scannedCount < JellyfinClient.MaxTracksPerSync) {
                coroutineContext.ensureActive()
                val page = withContext(LibraryScanDispatchers.Remote) {
                    client.fetchAudioPage(session, startIndex)
                }
                totalCount = page.totalCount
                if (page.items.isEmpty()) break
                for (item in page.items) {
                    scannedCount += 1
                    pending += item.toLibraryTrackEntity(endpoint, scanRunId)
                    if (pending.size >= batchSize) {
                        val written = writeRemoteBatch(dao, pending, existingFingerprints, editedTracks)
                        insertedCount += written.insertedCount
                        updatedCount += written.updatedCount
                        seenIds.addAll(written.seenIds)
                        changedSummaries.add(written.summaryKeys)
                        pending.clear()
                        emitProgress(phase = LibraryScanPhase.WritingDatabase, currentTitle = item.title)
                        yield()
                    }
                }
                startIndex += page.items.size
                emitProgress(
                    phase = LibraryScanPhase.QueryingMediaStore,
                    currentTitle = page.items.lastOrNull()?.title,
                )
                if (startIndex >= page.totalCount) break
                if (scannedCount >= JellyfinClient.MaxTracksPerSync) {
                    hitCap = true
                    break
                }
            }
            if (pending.isNotEmpty()) {
                val written = writeRemoteBatch(dao, pending, existingFingerprints, editedTracks)
                insertedCount += written.insertedCount
                updatedCount += written.updatedCount
                seenIds.addAll(written.seenIds)
                changedSummaries.add(written.summaryKeys)
            }
            emitProgress(phase = LibraryScanPhase.CleaningRemoved, currentTitle = null)
            val deletion = deleteMissingIfComplete(
                dao = dao,
                completeness = LibraryScanCompleteness(
                    querySucceeded = true,
                    scannedCount = scannedCount,
                    existingCount = existingFingerprints.size,
                    hitVisitCap = hitCap,
                ),
                missingIds = { LibraryScanPolicy.unseenIds(existingFingerprints.keys, seenIds) },
            )
            deletedCount = deletion.deletedCount
            changedSummaries.add(deletion.summaryKeys)
            rebuildSummariesIfNeeded(dao, changedSummaries.build())
            emitProgress(phase = LibraryScanPhase.Completed, currentTitle = null, isCompleted = true)
        } catch (error: CancellationException) {
            emitProgress(phase = LibraryScanPhase.Cancelled, currentTitle = null, isCompleted = true)
            throw error
        } catch (error: Throwable) {
            emitProgress(
                phase = LibraryScanPhase.Error,
                currentTitle = null,
                error = error.message ?: text(R.string.library_jellyfin_sync_failed),
                isCompleted = true,
            )
        }
    }.flowOn(LibraryScanDispatchers.Limited)

    suspend fun importM3uPlaylist(name: String, text: String): EchoPlaylist? {
        val preview = preparePlaylistImport(text)
        return createImportedPlaylist(name, preview)
    }

    suspend fun exportM3uPlaylist(playlistId: String): String? =
        exportPlaylistFile(playlistId, "", PlaylistExportFormat.M3u)

    suspend fun countTracks(): Int = database.trackDao().countTracks()

    suspend fun albumTitleIndex(letter: Char, remote: Boolean): Int {
        require(letter in 'A'..'Z')
        return database.trackDao().countAlbumsBeforeTitle(letter.toString(), remote)
    }

    suspend fun localTitleIndex(letter: Char): Int {
        require(letter in 'A'..'Z')
        return database.duplicateDao().count(SimpleSQLiteQuery("""SELECT COUNT(*) FROM library_tracks t
            WHERE t.source IN ('mediastore','saf') AND t.id NOT IN (SELECT trackId FROM library_hidden_tracks)
            AND ${LibraryDuplicateSql.visible("t")} AND t.title COLLATE NOCASE < ?""", arrayOf(letter.toString())))
    }

    suspend fun localTrackIndex(trackId: String, query: String, sort: LibraryTrackSortMode, filter: LibraryTrackFilter = LibraryTrackFilter()): Int? =
        withContext(Dispatchers.IO) {
            val trimmed = query.trim()
            val match = substringFtsQuery(trimmed)
            val useFts = match != null && canUseFts(database.trackDao(), match, trimmed)
            val orderedIds = trackPagingQuery(trimmed, match, useFts, sort, idsOnly = true, filter = filter)
            findLibraryTrackIndex(database, orderedIds, trackId)
        }

    suspend fun countTracksFromSource(source: String): Int =
        database.trackDao().countTracksFromSource(source)

    suspend fun recordPlayback(trackId: String) {
        database.trackDao().recordPlayback(
            trackId = trackId,
            playedAtEpochMs = System.currentTimeMillis(),
        )
    }

    private suspend fun canUseFts(dao: LibraryTrackDao, matchQuery: String, rawQuery: String): Boolean {
        if (matchQuery.isBlank() || rawQuery.isBlank()) return false
        return try {
            dao.validateFtsQuery(matchQuery)
            true
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            false
        }
    }

    private fun trackPagingQuery(
        query: String,
        matchQuery: String?,
        useFts: Boolean,
        sort: LibraryTrackSortMode,
        filter: LibraryTrackFilter = LibraryTrackFilter(),
        idsOnly: Boolean = false,
    ): SimpleSQLiteQuery = LibraryTrackQueryBuilder.boundQuery(
        query, matchQuery.takeIf { useFts }, sort, idsOnly = idsOnly, filter = filter,
    )

    private fun LibraryTrackEntity.albumKey(): String =
        resolvedAlbumKey()

    private fun LibraryTrackEntity.artistKey(): String =
        libraryArtistKey(normalizedArtist)

    private suspend fun refreshLegacyLibrarySearchIndex() {
        val dao = database.trackDao()
        var backfilled = false
        while (true) {
            val staleTracks = dao.getTracksNeedingPinyinBackfill(PINYIN_BACKFILL_BATCH_SIZE)
            if (staleTracks.isEmpty()) break
            val updated = staleTracks.map(LibraryPinyinBackfillPolicy::apply)
            val changed = updated.filterIndexed { index, next -> next != staleTracks[index] }
            if (changed.isEmpty()) break
            dao.upsertBatchWithFts(changed)
            backfilled = true
            yield()
        }
        if (backfilled) {
            dao.rebuildLibrarySummaries()
        }
    }

    private suspend fun backfillLocalFileTags() = withContext(LibraryScanDispatchers.Limited) {
        if (scanner.isLocalFileTagBackfillComplete()) return@withContext
        val dao = database.trackDao()
        val ids = dao.getLocalFileTagBackfillTrackIds()
        val pending = ArrayList<LibraryTrackEntity>()
        var changed = false
        suspend fun flushPending() {
            if (pending.isEmpty()) return
            dao.upsertBatchWithFts(pending.toList())
            pending.clear()
            changed = true
            yield()
        }
        for (chunk in ids.chunked(FILE_TAG_BACKFILL_BATCH_SIZE)) {
            coroutineContext.ensureActive()
            for (track in dao.getTracksByIds(chunk)) {
                coroutineContext.ensureActive()
                if (track.metadataEditedAtEpochMs != null) continue
                val tags = scanner.readAudioTagsFromUri(track.contentUri, track.mimeType) ?: continue
                val next = track.withAudioTags(tags).copy(
                    artworkUri = scanner.persistLocalArtwork(tags.artworkBytes) ?: track.artworkUri,
                )
                if (next.hasSameUserMetadata(track)) continue
                pending += next.withScanMetadata()
                if (pending.size >= DATABASE_BATCH_SIZE) flushPending()
            }
        }
        flushPending()
        if (changed) dao.rebuildLibrarySummaries()
        scanner.markLocalFileTagBackfillComplete()
    }

    private suspend fun backfillAggregationKeys() = withContext(LibraryScanDispatchers.Limited) {
        if (scanner.isAggregationKeyBackfillComplete()) return@withContext
        val dao = database.trackDao()
        val changed = backfillLibraryAggregationKeys(dao, DATABASE_BATCH_SIZE) { track ->
            track.copy(
                title = track.title.takeUnlessUnknownMetadata() ?: UnknownTrackTitle,
                artist = track.artist.takeUnlessUnknownMetadata() ?: canonicalUnknownArtist(),
                album = track.album.takeUnlessUnknownMetadata(),
                albumArtist = track.albumArtist.takeUnlessUnknownMetadata(),
            ).withScanMetadata()
        }
        if (changed) dao.rebuildLibrarySummaries()
        scanner.markAggregationKeyBackfillComplete()
    }

    private fun albumPlaybackQuery(albumKey: String, limit: Int): SimpleSQLiteQuery =
        SimpleSQLiteQuery(
            """
            SELECT * FROM visible_library_tracks
            WHERE (source = 'mediastore' OR source = 'saf')
              AND albumKey = ?
            ORDER BY
                CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
                CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
                title COLLATE NOCASE ASC
            LIMIT ?
            """.trimIndent(),
            arrayOf<Any>(albumKey, limit),
        )

    private fun remoteAlbumPlaybackQuery(source: String, albumKey: String, limit: Int): SimpleSQLiteQuery =
        SimpleSQLiteQuery(
            """
            SELECT * FROM visible_library_tracks
            WHERE source = ?
              AND albumKey = ?
            ORDER BY
                CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
                CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
                title COLLATE NOCASE ASC
            LIMIT ?
            """.trimIndent(),
            arrayOf<Any>(source, albumKey, limit),
        )

    private fun artistPlaybackQuery(artistKey: String, limit: Int): SimpleSQLiteQuery =
        if (LibraryAlbumArtistQuery.owns(artistKey)) LibraryAlbumArtistQuery.tracks(artistKey, limit = limit)
        else SimpleSQLiteQuery(
            """
            SELECT * FROM visible_library_tracks
            WHERE (source = 'mediastore' OR source = 'saf')
              AND id IN (SELECT trackId FROM library_track_artists WHERE artistKey = ?)
            ORDER BY
                album COLLATE NOCASE ASC,
                CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
                CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
                title COLLATE NOCASE ASC
            LIMIT ?
            """.trimIndent(),
            arrayOf<Any>(artistKey, limit),
        )

    private fun defaultPagingConfig(enablePlaceholders: Boolean = false): PagingConfig =
        PagingConfig(
            pageSize = 60,
            // Keep retained pages bounded when the UI leaves and re-enters the library.
            maxSize = 600,
            prefetchDistance = 20,
            enablePlaceholders = enablePlaceholders,
        )

    private suspend fun retainMetadataOnFailedReads(dao: LibraryTrackDao, batch: List<LibraryTrackEntity>): List<LibraryTrackEntity> =
        batch.map { incoming ->
            if (incoming.fingerprint != LibraryScanPolicy.PendingDocumentMetadataFingerprint) incoming
            else retainFailedScanMetadata(incoming, dao.getTrackById(incoming.id))
        }

    private suspend fun mergeDuplicateAliases(
        dao: LibraryTrackDao,
        aliases: Iterable<Pair<String, String>>,
        liveIds: MutableSet<String>,
        seenIds: MutableSet<String>,
    ) {
        val ranges = PersonalBookmarkRangeStore(appContext)
        mergeScanAliases(aliases, liveIds, seenIds) { oldId, targetId ->
            val plan = dao.planBookmarkMerge(oldId, targetId)
            if (plan == null || !plan.complete || !ranges.prepareMerge(plan.moves)) false
            else if (dao.mergeScanDuplicate(oldId, targetId, plan)) {
                ranges.completeMerge(plan.moves)
                true
            } else false
        }
    }

    private suspend fun reconcileLocalDuplicates(
        dao: LibraryTrackDao,
        documents: List<TrackFingerprint>,
        snapshots: Sequence<TrackFingerprint>,
        liveIds: MutableSet<String>,
        seenIds: MutableSet<String>,
    ) {
        if (documents.isEmpty()) return
        val candidates = documentDuplicateCandidates(snapshots, documents)
        if (candidates.isEmpty()) return
        val native = scanner.documentTreeDuplicateKeys(candidates, readMetadata = false)
        if (native.isEmpty()) return
        val cueChildren = LibraryScanPolicy.cueChildrenByBase(liveIds)
        val aliases = ArrayList<Pair<String, String>>()
        for (document in documents) {
            coroutineContext.ensureActive()
            if (document.id !in liveIds) continue
            val name = runCatching {
                val uri = android.net.Uri.parse(
                    CueSheetPolicy.playbackUri(document.contentUri),
                )
                if (uri.authority != "com.android.externalstorage.documents") return@runCatching null
                android.provider.DocumentsContract.getDocumentId(uri).substringAfter(':').substringAfterLast('/')
            }.getOrNull() ?: continue
            val target = native.find(
                relativePath = document.relativePath,
                sizeBytes = document.sizeBytes,
                dateModifiedSeconds = document.dateModifiedSeconds,
                displayName = name,
            ) ?: continue
            val destination = LibraryScanPolicy.duplicateMergeTarget(
                sourceId = document.id,
                nativeBaseId = target.id,
                liveIds = liveIds,
                cueChildren = cueChildren,
                confirmedIds = seenIds,
            ) ?: continue
            aliases += document.id to destination
            for (copy in native.otherCopies(target.id)) {
                if (copy.id == document.id || copy.id == destination || copy.id !in liveIds) continue
                val copyDestination = if (destination in liveIds && !CueSheetPolicy.isCueTrackId(copy.id)) {
                    destination
                } else {
                    LibraryScanPolicy.duplicateMergeTarget(copy.id, target.id, liveIds, cueChildren, seenIds)
                } ?: continue
                if (copy.id != copyDestination) aliases += copy.id to copyDestination
            }
        }
        mergeDuplicateAliases(dao, aliases, liveIds, seenIds)
    }

    private suspend fun collapseIndexedDuplicates(
        dao: LibraryTrackDao,
        index: LocalFileDuplicateIndex<String>,
        liveIds: MutableSet<String>,
        seenIds: MutableSet<String>,
    ) {
        val groups = index.duplicateGroups()
        if (groups.isEmpty()) return
        val cueChildren = LibraryScanPolicy.cueChildrenByBase(liveIds)
        val aliases = ArrayList<Pair<String, String>>()
        for ((keeper, copies) in groups) {
            for (copy in copies) {
                if (copy == keeper || copy !in liveIds) continue
                val destination = when {
                    keeper in liveIds -> keeper
                    else -> LibraryScanPolicy.duplicateMergeTarget(copy, keeper, liveIds, cueChildren, seenIds)
                } ?: continue
                if (copy != destination) aliases += copy to destination
            }
        }
        mergeDuplicateAliases(dao, aliases, liveIds, seenIds)
    }

    private suspend fun deleteMissingIfComplete(
        dao: LibraryTrackDao,
        completeness: LibraryScanCompleteness,
        missingIds: suspend () -> List<String>,
    ): LibraryScanDeletion {
        if (!LibraryScanPolicy.shouldDeleteMissingLibraryRows(completeness)) {
            return LibraryScanDeletion()
        }
        val ids = missingIds()
        if (ids.isEmpty()) return LibraryScanDeletion()
        val summaryKeys = LibrarySummaryKeyAccumulator()
        ids.chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.getSummaryKeyRows(chunk).forEach { row ->
                summaryKeys.add(row.toSummaryKeySet())
            }
            database.withTransaction {
                archiveMissingLocalTracks(chunk)
                dao.deleteScanBatch(chunk)
            }
            yield()
        }
        return LibraryScanDeletion(deletedCount = ids.size, summaryKeys = summaryKeys.build())
    }

    private fun classifyScanBatch(
        batch: List<LibraryTrackEntity>,
        existingFingerprints: Map<String, TrackFingerprint>,
        editedTracks: Map<String, LibraryTrackEntity>,
        scanRunId: Long,
    ): ClassifiedScanBatch {
        val inserts = ArrayList<LibraryTrackEntity>(batch.size)
        val updates = ArrayList<LibraryTrackEntity>(batch.size)
        val seenIds = ArrayList<String>(batch.size)
        batch.forEach { rawTrack ->
            val preserved = rawTrack.withPreservedUserMetadata(editedTracks[rawTrack.id])
            val incomingFingerprint = preserved.fingerprint ?: buildTrackFingerprint(preserved)
            seenIds += preserved.id
            when (
                LibraryScanPolicy.scanRowAction(
                    existingFingerprint = existingFingerprints[preserved.id]?.fingerprint,
                    incomingFingerprint = incomingFingerprint,
                    existingRating = existingFingerprints[preserved.id]?.embeddedRating,
                    incomingRating = preserved.embeddedRating,
                )
            ) {
                LibraryScanRowAction.Insert -> inserts += preserved.withScanMetadata(scanRunId, editedTracks[preserved.id])
                LibraryScanRowAction.Update -> updates += preserved.withScanMetadata(scanRunId, editedTracks[preserved.id])
                LibraryScanRowAction.RememberSeen -> Unit
            }
        }
        return ClassifiedScanBatch(inserts = inserts, updates = updates, seenIds = seenIds)
    }

    private suspend fun writeClassifiedScanBatch(dao: LibraryTrackDao, classified: ClassifiedScanBatch) {
        (classified.inserts + classified.updates).chunked(DATABASE_BATCH_SIZE).forEach { chunk ->
            dao.upsertScanBatch(chunk)
            yield()
        }
        if (LibraryScanPolicy.shouldStampLastSeenOnUnchangedRow()) {
            val unchangedIds = classified.seenIds.filter { id ->
                classified.inserts.none { it.id == id } && classified.updates.none { it.id == id }
            }
            val scanRunId = (classified.inserts + classified.updates).firstOrNull()?.lastSeenScanRunId ?: return
            unchangedIds.chunked(DATABASE_BATCH_SIZE).forEach { ids -> dao.markSeen(ids, scanRunId) }
        }
    }

    private suspend fun rebuildSummariesIfNeeded(
        dao: LibraryTrackDao,
        changedSummaries: LibrarySummaryKeySet,
    ) {
        if (changedSummaries.changedKeyCount <= 0) return
        val existingAlbumSummaries = dao.countAlbumSummaries()
        if (
            LibraryScanPolicy.shouldRebuildLibrarySummariesIncrementally(
                changedKeyCount = changedSummaries.changedKeyCount,
                existingAlbumSummaryCount = existingAlbumSummaries,
            )
        ) {
            dao.rebuildLibrarySummariesForKeys(
                albumKeys = changedSummaries.albumKeys,
                artistKeys = changedSummaries.artistKeys,
                folderKeys = changedSummaries.folderKeys,
                genreKeys = changedSummaries.genreKeys,
            )
        } else {
            dao.rebuildLibrarySummaries()
        }
    }

    private companion object {
        const val SCAN_BATCH_SIZE = 500
        const val DOCUMENT_TREE_SCAN_BATCH_SIZE = 200
        const val DATABASE_BATCH_SIZE = 500
        const val SAMPLE_RATE_BACKFILL_LIMIT = 400
        const val PINYIN_BACKFILL_BATCH_SIZE = 200
        const val PINYIN_BACKFILL_START_DELAY_MS = 750L
        const val FILE_TAG_BACKFILL_BATCH_SIZE = 50
        const val RECOMMENDED_TRACK_LIMIT = 8
        const val LISTEN_STATS_SEED_LIMIT = 256
        const val RECENT_ALBUM_LIMIT = 12
        const val SEARCH_RESULT_LIMIT_PER_TYPE = 6
        const val TRACK_QUEUE_LIMIT = 1_000
        const val AGGREGATION_QUEUE_LIMIT = 500
    }
}

data class LocalLibrarySearchResults(
    val tracks: List<LibraryTrackEntity> = emptyList(),
    val albums: List<AlbumSummary> = emptyList(),
    val artists: List<ArtistSummary> = emptyList(),
)

private fun LibraryTrackEntity.hasSameUserMetadata(other: LibraryTrackEntity): Boolean =
    title == other.title &&
        artist == other.artist &&
        album == other.album &&
        albumArtist == other.albumArtist &&
        artworkUri == other.artworkUri &&
        trackNumber == other.trackNumber &&
        discNumber == other.discNumber &&
        year == other.year &&
        composer == other.composer && genre == other.genre

private data class RemoteAlbumKey(
    val source: String,
    val albumKey: String,
) {
    companion object {
        fun parse(value: String): RemoteAlbumKey? {
            if (!value.startsWith(Prefix)) return null
            val parts = value.split("||", limit = 3)
            if (parts.size != 3 || parts[1].isBlank() || parts[2].isBlank()) return null
            return RemoteAlbumKey(source = parts[1], albumKey = parts[2])
        }

        private const val Prefix = "remote||"
    }
}

private data class LibraryScanDeletion(
    val deletedCount: Int = 0,
    val summaryKeys: LibrarySummaryKeySet = LibrarySummaryKeySet(),
)

private data class ClassifiedScanBatch(
    val inserts: List<LibraryTrackEntity>,
    val updates: List<LibraryTrackEntity>,
    val seenIds: List<String>,
) {
    fun summaryKeys(): LibrarySummaryKeySet = (inserts + updates).toSummaryKeySet()
}

private data class RemoteBatchWriteResult(
    val insertedCount: Int,
    val updatedCount: Int,
    val seenIds: List<String>,
    val summaryKeys: LibrarySummaryKeySet = LibrarySummaryKeySet(),
)

private suspend fun writeRemoteBatch(
    dao: LibraryTrackDao,
    tracks: List<LibraryTrackEntity>,
    existingFingerprints: Map<String, TrackFingerprint>,
    editedTracks: Map<String, LibraryTrackEntity>,
    enrichFileTags: ((LibraryTrackEntity, LibraryTrackEntity?) -> LibraryTrackEntity)? = null,
): RemoteBatchWriteResult {
    val inserts = ArrayList<LibraryTrackEntity>(tracks.size)
    val updates = ArrayList<LibraryTrackEntity>(tracks.size)
    val seenIds = ArrayList<String>(tracks.size)
    val existingByContentUri = HashMap<String, LibraryTrackEntity>()
    tracks.map { it.contentUri }.distinct().chunked(500).forEach { chunk ->
        dao.getTracksByContentUris(chunk).forEach { row ->
            existingByContentUri[row.contentUri] = row
        }
    }
    tracks.forEach { track ->
        val enriched = enrichFileTags?.invoke(track, existingByContentUri[track.contentUri]) ?: track
        val remapped = remapRemoteTrackIdentity(enriched, existingByContentUri)
        val preserved = remapped.prepareRemoteSyncTrack(editedTracks[remapped.id])
        seenIds += preserved.id
        val existingFingerprint = existingFingerprints[preserved.id]?.fingerprint
            ?: existingByContentUri[preserved.contentUri]?.fingerprint
        val action = if (remapped.id != track.id) {
            LibraryScanRowAction.Update
        } else {
            LibraryScanPolicy.scanRowAction(
                existingFingerprint = existingFingerprint,
                incomingFingerprint = preserved.fingerprint,
            )
        }
        when (action) {
            LibraryScanRowAction.Insert -> inserts += preserved
            LibraryScanRowAction.Update -> updates += preserved
            LibraryScanRowAction.RememberSeen -> Unit
        }
    }
    val mutated = inserts + updates
    val summaries = LibrarySummaryKeyAccumulator()
    summaries.add(mutated.toSummaryKeySet())
    mutated.map { it.id }.chunked(500).forEach { ids ->
        dao.getSummaryKeyRows(ids).forEach { summaries.add(it.toSummaryKeySet()) }
    }
    mutated.chunked(500).forEach { chunk -> dao.upsertBatchWithFts(chunk) }
    if (LibraryScanPolicy.shouldStampLastSeenOnUnchangedRow() && tracks.isNotEmpty()) {
        val unchangedIds = seenIds.filter { id ->
            inserts.none { it.id == id } && updates.none { it.id == id }
        }
        unchangedIds.chunked(500).forEach { ids -> dao.markSeen(ids, tracks.first().lastSeenScanRunId) }
    }
    return RemoteBatchWriteResult(
        insertedCount = inserts.size,
        updatedCount = updates.size,
        seenIds = seenIds,
        summaryKeys = summaries.build(),
    )
}
