package app.echo.android.data

import androidx.paging.PagingSource
import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.RawQuery
import androidx.room.Transaction
import androidx.room.Upsert
import androidx.sqlite.db.SupportSQLiteQuery
import app.echo.android.model.library.AlbumSummary
import app.echo.android.model.library.ArtistSummary
import app.echo.android.model.library.FolderSummary
import app.echo.android.model.library.LibraryStats
import kotlinx.coroutines.flow.Flow

data class TrackFingerprint(
    val id: String,
    val contentUri: String,
    val sampleRateHz: Int?,
    val fingerprint: String?,
    val sizeBytes: Long = 0L,
    val dateModifiedSeconds: Long = 0L,
    val relativePath: String? = null,
    val durationMs: Long = 0L,
    val fileName: String? = null,
    val embeddedRating: Int? = 0,
)

data class TrackAlbumKeyRow(
    val id: String,
    val albumKey: String,
)

data class TrackIdUriRow(
    val id: String,
    val contentUri: String,
)

data class TrackIdFingerprintRow(
    val id: String,
    val fingerprint: String?,
)

/** 删除候选的轻量投影:只取归属卷判定需要的列,避免大曲库时拉全指纹 */
data class TrackIdPathRow(
    val id: String,
    val relativePath: String?,
)

@Dao
interface LibraryTrackDao {
    @Query("""SELECT * FROM library_tracks WHERE id IN (
        SELECT MIN(id) FROM library_tracks WHERE source IN ('mediastore', 'saf') AND
        (id IN (SELECT trackId FROM library_track_artists WHERE artistKey = :artistKey) OR normalizedAlbumArtist = :name)
        GROUP BY COALESCE(relativePath, albumKey) ORDER BY MIN(id) LIMIT 3)""")
    suspend fun artistArtworkTracks(artistKey: String, name: String): List<LibraryTrackEntity>
    @Query("UPDATE library_tracks SET localRating = :rating, rating = COALESCE(:rating, embeddedRating, 0) WHERE id = :id AND source IN ('mediastore', 'saf')")
    suspend fun setLocalRating(id: String, rating: Int?): Int

    @Query("UPDATE library_tracks SET embeddedRating = :rating, localRating = NULL, rating = :rating WHERE id = :id AND source IN ('mediastore', 'saf')")
    suspend fun useEmbeddedRating(id: String, rating: Int): Int

    @Query("""UPDATE library_tracks SET
        localRating = COALESCE(localRating, (SELECT localRating FROM library_tracks WHERE id = :oldId)),
        embeddedRating = COALESCE(embeddedRating, (SELECT embeddedRating FROM library_tracks WHERE id = :oldId)),
        rating = COALESCE(localRating, (SELECT localRating FROM library_tracks WHERE id = :oldId), embeddedRating,
            (SELECT embeddedRating FROM library_tracks WHERE id = :oldId), 0)
        WHERE id = :targetId""")
    suspend fun mergeRatings(oldId: String, targetId: String)
    @Query("SELECT * FROM library_tracks WHERE source = :source AND (:query = '' OR title LIKE '%' || :query || '%' ESCAPE '\\' OR artist LIKE '%' || :query || '%' ESCAPE '\\') ORDER BY title COLLATE NOCASE, id")
    fun pageRemoteWritebackCandidates(source: String, query: String): PagingSource<Int, LibraryTrackEntity>

    @Query(LibraryAudioProfileQuery)
    suspend fun localAudioProfile(): List<LibraryAudioProfileBucket>

    @Query(
        """
        SELECT COUNT(*) AS trackCount,
            COALESCE(SUM(CASE WHEN artworkUri IS NULL OR TRIM(artworkUri) = '' THEN 1 ELSE 0 END), 0) AS missingCoverCount,
            COALESCE(SUM(CASE WHEN album IS NULL OR TRIM(album) = '' OR LOWER(TRIM(album)) IN ('<unknown>', 'unknown album', '未知专辑', '不明なアルバム') THEN 1 ELSE 0 END), 0) AS missingAlbumCount,
            COALESCE(SUM(CASE WHEN TRIM(artist) = '' OR LOWER(TRIM(artist)) IN ('<unknown>', 'unknown artist', '未知艺术家', '不明なアーティスト') THEN 1 ELSE 0 END), 0) AS missingArtistCount,
            COALESCE(SUM(CASE WHEN genre IS NULL OR TRIM(genre) = '' THEN 1 ELSE 0 END), 0) AS missingGenreCount,
            COALESCE(SUM(CASE WHEN year IS NULL OR year <= 0 THEN 1 ELSE 0 END), 0) AS missingYearCount,
            COALESCE(SUM(CASE WHEN durationMs <= 0 THEN 1 ELSE 0 END), 0) AS unknownDurationCount,
            COALESCE(SUM(CASE WHEN sizeBytes <= 0 THEN 1 ELSE 0 END), 0) AS unknownSizeCount,
            (SELECT COUNT(*) FROM library_folder_summaries) AS folderCount
        FROM library_tracks WHERE source = 'mediastore' OR source = 'saf'
        """,
    )
    suspend fun localHealthStats(): app.echo.android.model.library.LibraryHealthStats

    @Query(
        """
        SELECT id, contentUri, title, artist, album, durationMs, relativePath, fileName, clipStartMs, clipEndMs,
            sizeBytes, dateModifiedSeconds, fingerprint FROM library_tracks
        WHERE (source = 'mediastore' OR source = 'saf') AND id > :afterId AND id <= :lastId
        ORDER BY id LIMIT 64
        """,
    )
    suspend fun lyricsInspectionBatch(afterId: String, lastId: String): List<LibraryLyricsInspectionTrack>

    @Query("SELECT MAX(id) FROM library_tracks WHERE source = 'mediastore' OR source = 'saf'")
    suspend fun lyricsInspectionLastId(): String?

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        ORDER BY title COLLATE NOCASE ASC
        """,
    )
    fun pageTracks(): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT library_tracks.* FROM visible_library_tracks AS library_tracks
        JOIN library_tracks_fts ON library_tracks.id = library_tracks_fts.trackId
        WHERE library_tracks_fts MATCH :matchQuery
        ORDER BY
            CASE
                WHEN library_tracks.normalizedTitle LIKE :rankQuery THEN 0
                WHEN library_tracks.normalizedArtist LIKE :rankQuery THEN 1
                WHEN library_tracks.normalizedAlbum LIKE :rankQuery THEN 2
                ELSE 3
            END,
            library_tracks.title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByFts(matchQuery: String, rankQuery: String): PagingSource<Int, LibraryTrackEntity>

    @Query("SELECT trackId FROM library_tracks_fts WHERE library_tracks_fts MATCH :matchQuery LIMIT 1")
    suspend fun validateFtsQuery(matchQuery: String): String?

    @Query("""
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE source IN ('mediastore', 'saf')
          AND (contentUri LIKE 'content:%' OR contentUri LIKE 'file:%')
          AND (:query = '' OR title LIKE :pattern ESCAPE '\' OR artist LIKE :pattern ESCAPE '\' OR album LIKE :pattern ESCAPE '\')
        ORDER BY title COLLATE NOCASE, id LIMIT :limit OFFSET :offset
    """)
    suspend fun sharedLocalTracks(query: String, pattern: String, limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query("""
        SELECT COUNT(*) FROM visible_library_tracks AS library_tracks
        WHERE source IN ('mediastore', 'saf')
          AND (contentUri LIKE 'content:%' OR contentUri LIKE 'file:%')
          AND (:query = '' OR title LIKE :pattern ESCAPE '\' OR artist LIKE :pattern ESCAPE '\' OR album LIKE :pattern ESCAPE '\')
    """)
    suspend fun sharedLocalTrackCount(query: String, pattern: String): Int

    @Query("UPDATE library_tracks SET artworkUri = :uri WHERE id IN (:ids) AND (artworkUri IS NULL OR artworkUri = '' OR artworkUri LIKE 'content://media/%/audio/albumart/%')")
    suspend fun applyFolderArtwork(ids: List<String>, uri: String): Int

    @Query("SELECT * FROM library_tracks WHERE id = :trackId LIMIT 1")
    suspend fun getTrackById(trackId: String): LibraryTrackEntity?

    @Query(
        """
        SELECT id, title, artist, relativePath, contentUri, fileName
        FROM library_tracks
        WHERE source = 'mediastore' OR source = 'saf'
        """,
    )
    suspend fun getLocalM3uMatchRows(): List<M3uMatchRow>

    @Query("""
        SELECT id, title, artist, relativePath, contentUri, fileName FROM library_tracks
        WHERE id > :after AND (:localOnly = 0 OR source IN ('mediastore', 'saf'))
        ORDER BY id LIMIT 512
    """)
    suspend fun playlistMatchBatch(after: String, localOnly: Boolean = false): List<M3uMatchRow>

    @Query("SELECT id FROM library_tracks WHERE id > :after ORDER BY id LIMIT 500")
    suspend fun backupIdsAfter(after: String): List<String>

    @Query("SELECT * FROM library_tracks WHERE contentUri = :contentUri LIMIT 1")
    suspend fun getTrackByContentUri(contentUri: String): LibraryTrackEntity?

    @Query("SELECT * FROM library_tracks WHERE contentUri IN (:contentUris)")
    suspend fun getTracksByContentUris(contentUris: List<String>): List<LibraryTrackEntity>

    @RawQuery
    suspend fun trackIdsForDeletion(query: SupportSQLiteQuery): List<String>

    @Query("SELECT * FROM library_tracks WHERE source = :source AND metadataEditedAtEpochMs IS NOT NULL")
    suspend fun getMetadataEditedTracks(source: String): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
          AND metadataEditedAtEpochMs IS NOT NULL
        """,
    )
    suspend fun getMetadataEditedTracksInRelativePath(
        source: String,
        relativePathLike: String,
    ): List<LibraryTrackEntity>

    @RawQuery(
        observedEntities = [
            LibraryTrackEntity::class,
            LibraryTrackFtsEntity::class,
            LibraryPlaybackStatsEntity::class,
            LibraryFavoriteEntity::class,
            LibraryHiddenTrackEntity::class,
            LibraryDuplicateControl::class,
        ],
    )
    fun pageTracksSorted(query: SupportSQLiteQuery): PagingSource<Int, LibraryTrackEntity>

    @RawQuery(observedEntities = [LibraryTrackEntity::class, LibraryTrackFtsEntity::class,
        LibraryPlaybackStatsEntity::class, LibraryFavoriteEntity::class, LibraryHiddenTrackEntity::class,
        LibraryLyricsIndexEntity::class, LibraryDuplicateControl::class])
    fun pageTracksSortedWithLyrics(query: SupportSQLiteQuery): PagingSource<Int, LibraryTrackEntity>

    /** Orders without a stats join still observe favorite and hidden-track filters. */
    @RawQuery(observedEntities = [LibraryTrackEntity::class, LibraryTrackFtsEntity::class,
        LibraryFavoriteEntity::class, LibraryHiddenTrackEntity::class])
    fun pageTracksSortedWithoutStats(query: SupportSQLiteQuery): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT COUNT(*) FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND title COLLATE NOCASE < :letter
        """,
    )
    suspend fun countLocalTracksBeforeTitle(letter: String): Int

    @Query("SELECT COUNT(*) FROM library_album_summaries WHERE isRemote = :remote AND title COLLATE NOCASE < :letter")
    suspend fun countAlbumsBeforeTitle(letter: String, remote: Boolean): Int

    @RawQuery
    suspend fun queryTracks(query: SupportSQLiteQuery): List<LibraryTrackEntity>

    @Query("SELECT MIN(rowid) FROM library_tracks")
    suspend fun firstShuffleRowId(): Long?

    @Query("SELECT MAX(rowid) FROM library_tracks")
    suspend fun lastShuffleRowId(): Long?

    @RawQuery
    suspend fun queryTrackIds(query: SupportSQLiteQuery): List<String>

    @RawQuery
    suspend fun queryTrackCount(query: SupportSQLiteQuery): Int

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
        ORDER BY title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getTrackQueue(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT library_tracks.* FROM visible_library_tracks AS library_tracks
        JOIN library_tracks_fts ON library_tracks.id = library_tracks_fts.trackId
        WHERE library_tracks_fts MATCH :matchQuery
        ORDER BY
            CASE
                WHEN library_tracks.normalizedTitle LIKE :rankQuery THEN 0
                WHEN library_tracks.normalizedArtist LIKE :rankQuery THEN 1
                WHEN library_tracks.normalizedAlbum LIKE :rankQuery THEN 2
                ELSE 3
            END,
            library_tracks.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getTrackQueueByFts(
        matchQuery: String,
        rankQuery: String,
        limit: Int,
    ): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
        ORDER BY dateModifiedSeconds DESC, title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    fun observeRecommendedTracks(limit: Int): Flow<List<LibraryTrackEntity>>

    @Query(
        """
        SELECT
            COALESCE(SUM(trackCount), 0) AS trackCount,
            (SELECT COUNT(*) FROM library_album_summaries WHERE isRemote = 0) AS albumCount,
            (SELECT COUNT(*) FROM library_artist_summaries) AS artistCount,
            COALESCE(SUM(durationMs), 0) AS durationMs,
            COALESCE(SUM(totalSizeBytes), 0) AS totalSizeBytes
        FROM library_folder_summaries
        """,
    )
    fun observeLibraryStats(): Flow<LibraryStats>

    fun pageAlbums(query: String?, sort: String): PagingSource<Int, AlbumSummary> =
        pageAlbumsSorted(LibrarySummaryPagingQuery.albums(query, sort, remote = false))

    @RawQuery(observedEntities = [LibraryAlbumSummaryEntity::class])
    fun pageAlbumsSorted(query: SupportSQLiteQuery): PagingSource<Int, AlbumSummary>

    fun pageRemoteAlbums(query: String?, sort: String): PagingSource<Int, AlbumSummary> =
        pageRemoteAlbumsSorted(LibrarySummaryPagingQuery.albums(query, sort, remote = true))

    @RawQuery(observedEntities = [LibraryAlbumSummaryEntity::class])
    fun pageRemoteAlbumsSorted(query: SupportSQLiteQuery): PagingSource<Int, AlbumSummary>

    @Query(
        """
        SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds
        FROM library_album_summaries
        WHERE isRemote = 0
        ORDER BY addedAtSeconds DESC, title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    fun observeRecentlyAddedAlbums(limit: Int): Flow<List<AlbumSummary>>

    @Query(
        """
        SELECT
            s.albumKey AS albumKey,
            s.title AS title,
            s.albumArtist AS albumArtist,
            s.artist AS artist,
            s.artworkUri AS artworkUri,
            s.trackCount AS trackCount,
            s.durationMs AS durationMs,
            s.year AS year,
            s.addedAtSeconds AS addedAtSeconds,
            COALESCE(SUM(stats.playCount), 0) AS playCount,
            COALESCE(MAX(stats.lastPlayedAtEpochMs), 0) AS lastPlayedAtEpochMs,
            COALESCE(MAX(f.favoritedAtEpochMs), 0) AS favoritedAtEpochMs
        FROM library_album_summaries s
        INNER JOIN visible_library_tracks t ON t.albumKey = s.albumKey
        LEFT JOIN library_playback_stats stats ON stats.trackId = t.id
        LEFT JOIN library_favorites f ON f.trackId = t.id
        WHERE s.isRemote = 0
          AND (t.source = 'mediastore' OR t.source = 'saf')
        GROUP BY s.albumKey
        ORDER BY
            COALESCE(MAX(f.favoritedAtEpochMs), 0) DESC,
            COALESCE(SUM(stats.playCount), 0) DESC,
            COALESCE(MAX(stats.lastPlayedAtEpochMs), 0) DESC
        LIMIT :limit
        """,
    )
    fun observeAlbumListenStats(limit: Int): Flow<List<LibraryAlbumListenStatsRow>>

    fun pageArtists(query: String?, sort: String): PagingSource<Int, ArtistSummary> =
        pageArtistsSorted(LibrarySummaryPagingQuery.artists(query, sort))

    @RawQuery(observedEntities = [LibraryArtistSummaryEntity::class])
    fun pageArtistsSorted(query: SupportSQLiteQuery): PagingSource<Int, ArtistSummary>

    @RawQuery(observedEntities = [LibraryTrackEntity::class, LibraryTrackArtistEntity::class, LibraryHiddenTrackEntity::class])
    fun pageAlbumArtists(query: SupportSQLiteQuery): PagingSource<Int, ArtistSummary>

    @RawQuery(observedEntities = [LibraryTrackEntity::class, LibraryTrackArtistEntity::class, LibraryHiddenTrackEntity::class])
    fun observeAlbumArtistSummary(query: SupportSQLiteQuery): Flow<ArtistSummary?>

    @RawQuery(observedEntities = [LibraryAlbumSummaryEntity::class, LibraryTrackEntity::class,
        LibraryTrackArtistEntity::class, LibraryHiddenTrackEntity::class])
    fun pageAlbumsByAlbumArtist(query: SupportSQLiteQuery): PagingSource<Int, AlbumSummary>

    fun pageGenres(query: String?, sort: String): PagingSource<Int, app.echo.android.model.library.GenreSummary> =
        pageGenresSorted(LibrarySummaryPagingQuery.genres(query, sort))

    @RawQuery(observedEntities = [LibraryGenreSummaryEntity::class])
    fun pageGenresSorted(query: SupportSQLiteQuery): PagingSource<Int, app.echo.android.model.library.GenreSummary>

    @Query(
        """
        SELECT composerKey AS genreKey, composer AS name, MAX(artworkUri) AS artworkUri,
               COUNT(DISTINCT albumKey) AS albumCount, COUNT(*) AS trackCount,
               COALESCE(SUM(durationMs), 0) AS durationMs
        FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND composerKey IS NOT NULL AND trim(composerKey) != ''
          AND (:query IS NULL OR composer LIKE '%' || :query || '%' OR composerKey LIKE '%' || :query || '%')
        GROUP BY composerKey
        ORDER BY
            CASE WHEN :sort = 'AlbumCount' THEN COUNT(DISTINCT albumKey) END DESC,
            CASE WHEN :sort = 'TrackCount' THEN COUNT(*) END DESC,
            composer COLLATE NOCASE ASC
        """,
    )
    fun pageComposers(query: String?, sort: String): PagingSource<Int, app.echo.android.model.library.GenreSummary>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE composerKey = :composerKey AND (source = 'mediastore' OR source = 'saf')
        ORDER BY album COLLATE NOCASE ASC, CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC, trackNumber ASC, title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByComposer(composerKey: String): PagingSource<Int, LibraryTrackEntity>

    fun pageFolders(query: String?, sort: String): PagingSource<Int, FolderSummary> =
        pageFoldersSorted(LibrarySummaryPagingQuery.folders(query, sort))

    @RawQuery(observedEntities = [LibraryFolderSummaryEntity::class])
    fun pageFoldersSorted(query: SupportSQLiteQuery): PagingSource<Int, FolderSummary>

    @Query(
        """
        SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds
        FROM library_album_summaries
        WHERE albumKey = :albumKey
        LIMIT 1
        """,
    )
    suspend fun getAlbumSummary(albumKey: String): AlbumSummary?

    @Query(
        """
        SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds
        FROM library_album_summaries
        WHERE albumKey = 'remote||' || :source || '||' || :albumKey
        LIMIT 1
        """,
    )
    suspend fun getRemoteAlbumSummary(source: String, albumKey: String): AlbumSummary?
    @Query("SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds FROM library_album_summaries WHERE isRemote = 1 AND (title LIKE '%' || :query || '%' ESCAPE '\\' OR artist LIKE '%' || :query || '%' ESCAPE '\\') ORDER BY title COLLATE NOCASE LIMIT 30")
    suspend fun searchRemoteAlbumSummaries(query: String): List<AlbumSummary>

    @Query(
        """
        SELECT artistKey, name, artworkUri, albumCount, trackCount, durationMs
        FROM library_artist_summaries
        WHERE artistKey = :artistKey
        LIMIT 1
        """,
    )
    suspend fun getArtistSummary(artistKey: String): ArtistSummary?

    @Query("SELECT artistKey, name, artworkUri, albumCount, trackCount, durationMs FROM library_artist_summaries WHERE artistKey IN (:artistKeys)")
    suspend fun getArtistSummaries(artistKeys: List<String>): List<ArtistSummary>

    @Query(
        """
        SELECT genreKey, name, artworkUri, albumCount, trackCount, durationMs
        FROM library_genre_summaries
        WHERE genreKey = :genreKey
        LIMIT 1
        """,
    )
    suspend fun getGenreSummary(genreKey: String): app.echo.android.model.library.GenreSummary?

    @Query(
        """
        SELECT folderKey, path, artworkUri, trackCount, albumCount, artistCount,
               durationMs, totalSizeBytes, latestModifiedSeconds
        FROM library_folder_summaries
        WHERE folderKey = :folderKey
        LIMIT 1
        """,
    )
    suspend fun getFolderSummary(folderKey: String): FolderSummary?

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND albumKey = :albumKey
        ORDER BY
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByAlbum(albumKey: String): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE source = :source
          AND albumKey = :albumKey
        ORDER BY
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByRemoteAlbum(source: String, albumKey: String): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE source IN ('mediastore', 'saf') AND id IN (SELECT trackId FROM library_track_artists WHERE artistKey = :artistKey)
          AND (:query IS NULL OR instr(lower(title), lower(:query)) > 0
               OR instr(lower(COALESCE(album, '')), lower(:query)) > 0)
        ORDER BY
            CASE WHEN :sort = 'Title' THEN title END COLLATE NOCASE ASC,
            CASE WHEN :sort = 'Duration' THEN durationMs END DESC,
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC, COALESCE(trackNumber, 0) ASC,
            title COLLATE NOCASE ASC, id ASC
        """,
    )
    fun pageTracksByArtist(
        artistKey: String,
        query: String? = null,
        sort: String = "Album",
    ): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds
        FROM library_album_summaries
        WHERE isRemote = 0 AND albumKey IN (
            SELECT DISTINCT albumKey FROM visible_library_tracks AS library_tracks
            WHERE id IN (SELECT trackId FROM library_track_artists WHERE artistKey = :artistKey) AND source IN ('mediastore', 'saf')
        )
        ORDER BY year DESC, title COLLATE NOCASE ASC, albumKey ASC
        """,
    )
    fun pageAlbumsByArtist(artistKey: String): PagingSource<Int, AlbumSummary>

    @Query("SELECT artistKey, name, artworkUri, albumCount, trackCount, durationMs FROM library_artist_summaries WHERE artistKey = :artistKey")
    fun observeArtistSummary(artistKey: String): Flow<ArtistSummary?>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND genreKey = :genreKey
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByGenre(genreKey: String): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND (
            (:folderKey = '' AND (relativePath IS NULL OR trim(relativePath) = ''))
            OR relativePath = :folderKey
          )
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    fun pageTracksByFolder(folderKey: String): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND albumKey = :albumKey
        ORDER BY
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    suspend fun getTracksByAlbum(albumKey: String): List<LibraryTrackEntity>

    @Query(
        """
        SELECT albumKey, title, albumArtist, artist, artworkUri, trackCount, durationMs, year, addedAtSeconds
        FROM library_album_summaries
        WHERE isRemote = 0
        ORDER BY title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listAlbumsForBrowse(limit: Int, offset: Int): List<AlbumSummary>

    @Query(
        """
        SELECT artistKey, name, artworkUri, albumCount, trackCount, durationMs
        FROM library_artist_summaries
        ORDER BY name COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listArtistsForBrowse(limit: Int, offset: Int): List<ArtistSummary>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
        ORDER BY dateModifiedSeconds DESC, title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listRecentTracksForBrowse(limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND albumKey = :albumKey
        ORDER BY
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listTracksByAlbumForBrowse(
        albumKey: String,
        limit: Int,
        offset: Int,
    ): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND id IN (SELECT trackId FROM library_track_artists WHERE artistKey = :artistKey)
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listTracksByArtistForBrowse(
        artistKey: String,
        limit: Int,
        offset: Int,
    ): List<LibraryTrackEntity>

    @Query(
        """
        SELECT genreKey, name, artworkUri, albumCount, trackCount, durationMs
        FROM library_genre_summaries
        ORDER BY name COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listGenresForBrowse(limit: Int, offset: Int): List<app.echo.android.model.library.GenreSummary>

    @Query(
        """
        SELECT folderKey, path, artworkUri, trackCount, albumCount, artistCount,
               durationMs, totalSizeBytes, latestModifiedSeconds
        FROM library_folder_summaries
        ORDER BY CASE WHEN folderKey = '' THEN 1 ELSE 0 END, path COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listFoldersForBrowse(limit: Int, offset: Int): List<FolderSummary>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND genreKey = :genreKey
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listTracksByGenreForBrowse(
        genreKey: String,
        limit: Int,
        offset: Int,
    ): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND (
            (:folderKey = '' AND (relativePath IS NULL OR trim(relativePath) = ''))
            OR relativePath = :folderKey
          )
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listTracksByFolderForBrowse(
        folderKey: String,
        limit: Int,
        offset: Int,
    ): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE source = :source
          AND albumKey = :albumKey
        ORDER BY
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    suspend fun getTracksByRemoteAlbum(source: String, albumKey: String): List<LibraryTrackEntity>

    @RawQuery
    suspend fun getAlbumTracksForPlayback(query: SupportSQLiteQuery): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND id IN (SELECT trackId FROM library_track_artists WHERE artistKey = :artistKey)
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        """,
    )
    suspend fun getTracksByArtist(artistKey: String): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND genreKey = :genreKey
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getTracksByGenre(genreKey: String, limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND composerKey = :composerKey
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getTracksByComposer(composerKey: String, limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND (
            (:folderKey = '' AND (relativePath IS NULL OR trim(relativePath) = ''))
            OR relativePath = :folderKey
          )
        ORDER BY
            album COLLATE NOCASE ASC,
            CASE WHEN discNumber > 0 THEN discNumber ELSE 1 END ASC,
            CASE WHEN trackNumber IS NULL THEN 0 ELSE trackNumber END ASC,
            title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getTracksByFolderForPlayback(folderKey: String, limit: Int): List<LibraryTrackEntity>

    @RawQuery
    suspend fun getArtistTracksForPlayback(query: SupportSQLiteQuery): List<LibraryTrackEntity>

    @Query(
        """
        SELECT
          (SELECT COUNT(*) FROM visible_library_tracks t
             INNER JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0)
            AS recentCount,
          (SELECT COUNT(*) FROM visible_library_tracks t
             INNER JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.playCount > 0)
            AS frequentCount,
          (SELECT COUNT(*) FROM visible_library_tracks t
             LEFT JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf')
               AND (s.trackId IS NULL OR s.playCount = 0))
            AS neverCount,
          (SELECT COUNT(*) FROM visible_library_tracks t
             WHERE t.source = 'mediastore' OR t.source = 'saf')
            AS addedCount,
          (SELECT t.artworkUri FROM visible_library_tracks t
             INNER JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0
             ORDER BY s.lastPlayedAtEpochMs DESC LIMIT 1)
            AS recentArtworkUri,
          (SELECT t.artworkUri FROM visible_library_tracks t
             INNER JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.playCount > 0
             ORDER BY s.playCount DESC, s.lastPlayedAtEpochMs DESC LIMIT 1)
            AS frequentArtworkUri,
          (SELECT t.artworkUri FROM visible_library_tracks t
             LEFT JOIN library_playback_stats s ON s.trackId = t.id
             WHERE (t.source = 'mediastore' OR t.source = 'saf')
               AND (s.trackId IS NULL OR s.playCount = 0)
             ORDER BY t.title COLLATE NOCASE ASC LIMIT 1)
            AS neverArtworkUri,
          (SELECT t.artworkUri FROM visible_library_tracks t
             WHERE t.source = 'mediastore' OR t.source = 'saf'
             ORDER BY t.dateModifiedSeconds DESC, t.title COLLATE NOCASE ASC LIMIT 1)
            AS addedArtworkUri
        """,
    )
    fun observeSmartPlaylistStats(): Flow<LibrarySmartPlaylistStats>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0
        ORDER BY s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        """,
    )
    fun pageRecentlyPlayedTracks(): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.playCount > 0
        ORDER BY s.playCount DESC, s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        """,
    )
    fun pageFrequentlyPlayedTracks(): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        LEFT JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf')
          AND (s.trackId IS NULL OR s.playCount = 0)
        ORDER BY t.title COLLATE NOCASE ASC
        """,
    )
    fun pageNeverPlayedTracks(): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        WHERE t.source = 'mediastore' OR t.source = 'saf'
        ORDER BY t.dateModifiedSeconds DESC, t.title COLLATE NOCASE ASC
        """,
    )
    fun pageRecentlyAddedTracks(): PagingSource<Int, LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0
        ORDER BY s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    fun observeRecentlyPlayedTracks(limit: Int): Flow<List<LibraryTrackEntity>>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0
        ORDER BY s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getRecentlyPlayedTracksForPlayback(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.playCount > 0
        ORDER BY s.playCount DESC, s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getFrequentlyPlayedTracksForPlayback(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        LEFT JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf')
          AND (s.trackId IS NULL OR s.playCount = 0)
        ORDER BY t.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getNeverPlayedTracksForPlayback(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        WHERE t.source = 'mediastore' OR t.source = 'saf'
        ORDER BY t.dateModifiedSeconds DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun getRecentlyAddedTracksForPlayback(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.lastPlayedAtEpochMs > 0
        ORDER BY s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listRecentlyPlayedTracksForBrowse(limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        INNER JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf') AND s.playCount > 0
        ORDER BY s.playCount DESC, s.lastPlayedAtEpochMs DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listFrequentlyPlayedTracksForBrowse(limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        LEFT JOIN library_playback_stats s ON s.trackId = t.id
        WHERE (t.source = 'mediastore' OR t.source = 'saf')
          AND (s.trackId IS NULL OR s.playCount = 0)
        ORDER BY t.title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listNeverPlayedTracksForBrowse(limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT t.* FROM visible_library_tracks t
        WHERE t.source = 'mediastore' OR t.source = 'saf'
        ORDER BY t.dateModifiedSeconds DESC, t.title COLLATE NOCASE ASC
        LIMIT :limit OFFSET :offset
        """,
    )
    suspend fun listRecentlyAddedTracksForBrowse(limit: Int, offset: Int): List<LibraryTrackEntity>

    @Query("SELECT COUNT(*) FROM library_tracks")
    suspend fun countTracks(): Int

    @Query("SELECT COUNT(*) FROM library_tracks WHERE source = :source")
    suspend fun countTracksFromSource(source: String): Int

    @Query("SELECT id, contentUri, sampleRateHz, fingerprint, sizeBytes, dateModifiedSeconds, relativePath, durationMs, fileName, embeddedRating FROM library_tracks WHERE id LIKE 'saf:%' AND source IN ('saf', 'mediastore')")
    suspend fun getDocumentFingerprints(): List<TrackFingerprint>

    @Query("SELECT DISTINCT artworkUri FROM library_tracks WHERE artworkUri LIKE 'file:%'")
    suspend fun getLocalFileArtworkUris(): List<String>

    @Query(
        """
        SELECT id, contentUri, sampleRateHz, fingerprint, sizeBytes, dateModifiedSeconds, relativePath, durationMs, fileName, embeddedRating
        FROM library_tracks
        WHERE source = :source
        """,
    )
    suspend fun getExistingMediaStoreFingerprints(source: String = "mediastore"): List<TrackFingerprint>

    @Query(
        """
        SELECT id, contentUri, sampleRateHz, fingerprint, sizeBytes, dateModifiedSeconds, relativePath, durationMs, fileName, embeddedRating
        FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
        """,
    )
    suspend fun getExistingMediaStoreFingerprintsInRelativePath(
        source: String,
        relativePathLike: String,
    ): List<TrackFingerprint>

    @Query(
        """
        SELECT * FROM library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND (sampleRateHz IS NULL OR sampleRateHz <= 0)
        LIMIT :limit
        """,
    )
    suspend fun getTracksMissingSampleRate(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT id FROM library_tracks
        WHERE metadataEditedAtEpochMs IS NULL
          AND (source = 'mediastore' OR source = 'saf')
          AND id NOT LIKE '%#cue:%'
          AND clipStartMs = 0 AND clipEndMs = 0
          AND (
            lower(ifnull(mimeType, '')) IN (
                'audio/wav', 'audio/x-wav', 'audio/wave', 'audio/vnd.wave',
                'audio/flac', 'audio/x-flac', 'application/flac', 'application/x-flac',
                'audio/mpeg', 'audio/mp3', 'audio/x-mp3', 'audio/mp2', 'audio/aac', 'audio/aac-adts',
                'audio/dsf', 'audio/dff', 'audio/x-dsf', 'audio/x-dff',
                'audio/mp4', 'audio/x-m4a', 'audio/m4a', 'video/mp4', 'application/mp4',
                'audio/ogg', 'application/ogg', 'audio/vorbis', 'audio/opus'
            )
            OR lower(ifnull(contentUri, '')) LIKE '%.wav'
            OR lower(ifnull(contentUri, '')) LIKE '%.wav%'
            OR lower(ifnull(contentUri, '')) LIKE '%.flac%'
            OR lower(ifnull(contentUri, '')) LIKE '%.mp3%'
            OR lower(ifnull(contentUri, '')) LIKE '%.mp2%'
            OR lower(ifnull(contentUri, '')) LIKE '%.aac%'
            OR lower(ifnull(contentUri, '')) LIKE '%.adts%'
            OR lower(ifnull(contentUri, '')) LIKE '%.dsf%'
            OR lower(ifnull(contentUri, '')) LIKE '%.dff%'
            OR lower(ifnull(contentUri, '')) LIKE '%.m4a%'
            OR lower(ifnull(contentUri, '')) LIKE '%.m4b%'
            OR lower(ifnull(contentUri, '')) LIKE '%.mp4%'
            OR lower(ifnull(contentUri, '')) LIKE '%.ogg%'
            OR lower(ifnull(contentUri, '')) LIKE '%.oga%'
            OR lower(ifnull(contentUri, '')) LIKE '%.opus%'
          )
        """,
    )
    suspend fun getLocalFileTagBackfillTrackIds(): List<String>

    @Query("""
        SELECT * FROM library_tracks WHERE id > :afterId
          AND source IN ('mediastore', 'saf')
          AND (metadataEditedAtEpochMs IS NULL OR (
            lower(ifnull(fileName, '')) GLOB '*.ape' AND ifnull(mimeType, '') <> 'audio/ape'
          ))
          AND id NOT LIKE '%#cue:%' AND clipStartMs = 0 AND clipEndMs = 0
          AND (:apeOnly = 0 OR lower(ifnull(fileName, '')) GLOB '*.ape'
            OR lower(ifnull(mimeType, '')) IN ('audio/ape', 'audio/x-ape', 'audio/x-monkeys-audio'))
          AND (
            lower(ifnull(mimeType, '')) IN (
              'audio/ape', 'audio/x-ape', 'audio/x-monkeys-audio', 'audio/x-wavpack', 'audio/wavpack',
              'audio/aiff', 'audio/x-aiff', 'audio/x-ms-wma', 'audio/x-ms-asf',
              'audio/x-tta', 'audio/tta', 'audio/x-tak', 'audio/tak', 'audio/x-w64', 'audio/w64'
            )
            OR lower(ifnull(fileName, '')) GLOB '*.ape'
            OR lower(ifnull(fileName, '')) GLOB '*.wv'
            OR lower(ifnull(fileName, '')) GLOB '*.aif'
            OR lower(ifnull(fileName, '')) GLOB '*.aiff'
            OR lower(ifnull(fileName, '')) GLOB '*.aifc'
            OR lower(ifnull(fileName, '')) GLOB '*.wma'
            OR lower(ifnull(fileName, '')) GLOB '*.asf'
            OR lower(ifnull(fileName, '')) GLOB '*.tta'
            OR lower(ifnull(fileName, '')) GLOB '*.tak'
            OR lower(ifnull(fileName, '')) GLOB '*.w64'
            OR (durationMs = 0 AND lower(ifnull(mimeType, '')) IN ('audio/wav', 'audio/x-wav', 'audio/wave', 'audio/vnd.wave'))
          ) ORDER BY id LIMIT :limit
    """)
    suspend fun getExtendedAudioBackfillPage(afterId: String, limit: Int, apeOnly: Boolean): List<LibraryTrackEntity>

    @Query("SELECT * FROM library_tracks WHERE id IN (:ids)")
    suspend fun getTracksByIds(ids: List<String>): List<LibraryTrackEntity>

    @Query("SELECT EXISTS(SELECT 1 FROM library_tracks WHERE source = :source AND (normalizedArtist = :artist OR normalizedAlbumArtist = :artist) LIMIT 1)")
    suspend fun hasSubsonicArtist(source: String, artist: String): Boolean

    @Query("SELECT EXISTS(SELECT 1 FROM library_tracks WHERE source = :source AND normalizedAlbum = :album AND (normalizedAlbumArtist = :artist OR normalizedArtist = :artist) LIMIT 1)")
    suspend fun hasSubsonicAlbum(source: String, album: String, artist: String): Boolean

    @Query("SELECT id, albumKey FROM library_tracks WHERE source = :source")
    suspend fun getTrackAlbumKeys(source: String): List<TrackAlbumKeyRow>

    @Upsert
    suspend fun upsertTrackRows(tracks: List<LibraryTrackEntity>)

    @Query("DELETE FROM library_track_artists WHERE trackId IN (:ids)")
    suspend fun deleteArtistMemberships(ids: List<String>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertArtistMemberships(rows: List<LibraryTrackArtistEntity>)

    @Query("DELETE FROM library_music_relations WHERE trackId IN (:ids)")
    suspend fun deleteMusicRelationMemberships(ids: List<String>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertMusicRelationMemberships(rows: List<LibraryMusicRelationEntity>)

    @Transaction
    suspend fun upsertBatch(tracks: List<LibraryTrackEntity>) {
        if (tracks.isEmpty()) return
        val previous = tracks.map { it.id }.chunked(400).flatMap { getTracksByIds(it) }.associateBy { it.id }
        upsertTrackRows(tracks.map { it.withPreservedRating(previous[it.id]) })
        deleteArtistMemberships(tracks.map { it.id })
        val memberships = tracks.flatMap(LibraryArtistPolicy::memberships)
        memberships.chunked(500).forEach { insertArtistMemberships(it) }
        deleteMusicRelationMemberships(tracks.map { it.id })
        tracks.flatMap(::musicRelationMemberships).chunked(500).forEach { insertMusicRelationMemberships(it) }
    }

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertFtsBatch(tracks: List<LibraryTrackFtsEntity>)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertPlaybackStats(stats: LibraryPlaybackStatsEntity): Long

    @Query(
        """
        UPDATE library_playback_stats
        SET playCount = playCount + 1,
            lastPlayedAtEpochMs = :playedAtEpochMs
        WHERE trackId = :trackId
        """,
    )
    suspend fun incrementPlaybackStats(trackId: String, playedAtEpochMs: Long): Int

    @Transaction
    suspend fun recordPlayback(trackId: String, playedAtEpochMs: Long) {
        val inserted = insertPlaybackStats(
            LibraryPlaybackStatsEntity(
                trackId = trackId,
                playCount = 1,
                lastPlayedAtEpochMs = playedAtEpochMs,
            ),
        )
        if (inserted == -1L) {
            incrementPlaybackStats(trackId, playedAtEpochMs)
        }
    }

    @Query("DELETE FROM library_tracks_fts WHERE trackId IN (:trackIds)")
    suspend fun deleteFtsByTrackIds(trackIds: List<String>): Int

    @Query("DELETE FROM library_tracks_fts")
    suspend fun clearFts()

    @Query("SELECT * FROM library_tracks")
    suspend fun getAllTracksForFtsRebuild(): List<LibraryTrackEntity>

    @Query("SELECT * FROM library_tracks ORDER BY id LIMIT :limit")
    suspend fun getAggregationBackfillFirstTracks(limit: Int): List<LibraryTrackEntity>

    @Query("SELECT * FROM library_tracks WHERE id > :afterId ORDER BY id LIMIT :limit")
    suspend fun getAggregationBackfillTracksAfter(afterId: String, limit: Int): List<LibraryTrackEntity>

    @Query("""
        SELECT id, normalizedAlbum, album, relativePath FROM library_tracks
        WHERE source IN ('mediastore', 'saf') ORDER BY id LIMIT :limit
    """)
    suspend fun getLocalAlbumGroupingFirstRows(limit: Int): List<LibraryAlbumGroupingRow>

    @Query("""
        SELECT id, normalizedAlbum, album, relativePath FROM library_tracks
        WHERE source IN ('mediastore', 'saf') AND id > :afterId
        ORDER BY id LIMIT :limit
    """)
    suspend fun getLocalAlbumGroupingRowsAfter(afterId: String, limit: Int): List<LibraryAlbumGroupingRow>

    @Query("SELECT * FROM library_tracks WHERE source = 'mediastore' OR source = 'saf'")
    suspend fun getLocalLibraryTracks(): List<LibraryTrackEntity>

    @Query("""
        SELECT id, source, albumKey, artistKey, genreKey, artist, album, albumArtist,
               normalizedAlbum, normalizedAlbumArtist, normalizedArtist, relativePath,
               artworkUri, metadataEditedAtEpochMs
        FROM library_tracks WHERE source IN ('mediastore', 'saf')
    """)
    suspend fun getLocalLibraryRegroupRows(): List<LibraryAlbumRegroupRow>

    @Query("SELECT id, relativePath FROM library_tracks WHERE source = 'mediastore' OR source = 'saf'")
    suspend fun getLocalIdPaths(): List<TrackIdPathRow>

    @Query(
        """
        SELECT * FROM library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND normalizedAlbum = :normalizedAlbum
        """,
    )
    suspend fun getLocalTracksByNormalizedAlbum(normalizedAlbum: String): List<LibraryTrackEntity>

    @Query("""
        SELECT * FROM library_tracks
        WHERE source IN ('mediastore', 'saf')
          AND normalizedAlbum >= :prefix AND normalizedAlbum < :prefixEnd
    """)
    suspend fun getLocalAlbumGroupingCandidates(prefix: String, prefixEnd: String): List<LibraryTrackEntity>

    @Query(
        """
        SELECT library_tracks.id FROM library_tracks
        LEFT JOIN library_tracks_fts ON library_tracks.id = library_tracks_fts.trackId
        WHERE library_tracks_fts.trackId IS NULL
           OR (pinyinTitle IS NOT NULL AND trim(pinyinTitle) != '' AND instr(library_tracks_fts.normalizedText, pinyinTitle) = 0)
           OR (pinyinArtist IS NOT NULL AND trim(pinyinArtist) != '' AND instr(library_tracks_fts.normalizedText, pinyinArtist) = 0)
           OR (pinyinAlbum IS NOT NULL AND trim(pinyinAlbum) != '' AND instr(library_tracks_fts.normalizedText, pinyinAlbum) = 0)
        LIMIT 1
        """,
    )
    suspend fun findTrackWithStaleFtsSearchData(): String?

    @Query(
        """
        SELECT * FROM library_tracks
        WHERE (title GLOB '*[^ -~]*' AND (pinyinTitle IS NULL OR pinyinTitle = normalizedTitle))
           OR (artist GLOB '*[^ -~]*' AND (pinyinArtist IS NULL OR pinyinArtist = normalizedArtist))
           OR (album IS NOT NULL AND album GLOB '*[^ -~]*' AND (pinyinAlbum IS NULL OR pinyinAlbum = normalizedAlbum))
        LIMIT :limit
        """,
    )
    suspend fun getTracksNeedingPinyinBackfill(limit: Int): List<LibraryTrackEntity>

    @Query(
        """
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND (
            normalizedTitle LIKE '%' || lower(trim(:query)) || '%'
            OR normalizedArtist LIKE '%' || lower(trim(:query)) || '%'
            OR normalizedAlbum LIKE '%' || lower(trim(:query)) || '%'
            OR normalizedAlbumArtist LIKE '%' || lower(trim(:query)) || '%'
            OR pinyinTitle LIKE '%' || lower(trim(:query)) || '%'
            OR pinyinArtist LIKE '%' || lower(trim(:query)) || '%'
            OR pinyinAlbum LIKE '%' || lower(trim(:query)) || '%'
          )
        ORDER BY
            CASE
                WHEN normalizedTitle LIKE lower(trim(:query)) || '%' THEN 0
                WHEN pinyinTitle LIKE lower(trim(:query)) || '%' THEN 1
                WHEN normalizedArtist LIKE lower(trim(:query)) || '%' THEN 2
                WHEN pinyinArtist LIKE lower(trim(:query)) || '%' THEN 3
                WHEN normalizedAlbum LIKE lower(trim(:query)) || '%' THEN 4
                WHEN pinyinAlbum LIKE lower(trim(:query)) || '%' THEN 5
                ELSE 6
            END,
            title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun searchTracks(query: String, limit: Int): List<LibraryTrackEntity>

    @Query("""
        SELECT * FROM visible_library_tracks AS library_tracks
        WHERE instr(lower(title), lower(:title)) > 0
          AND (:artist = '' OR instr(lower(artist), lower(:artist)) > 0)
          AND (:album = '' OR instr(lower(album), lower(:album)) > 0)
        ORDER BY CASE WHEN lower(title) = lower(:title) THEN 0 ELSE 1 END,
                 title COLLATE NOCASE, id
        LIMIT :limit
    """)
    suspend fun searchVoiceTracks(title: String, artist: String, album: String, limit: Int): List<LibraryTrackEntity>

    @Query("""
        SELECT genreKey, name, artworkUri, albumCount, trackCount, durationMs
        FROM library_genre_summaries
        WHERE instr(lower(name), lower(:query)) > 0
        ORDER BY CASE WHEN lower(name) = lower(:query) THEN 0 ELSE 1 END, name COLLATE NOCASE
        LIMIT :limit
    """)
    suspend fun searchVoiceGenres(query: String, limit: Int): List<app.echo.android.model.library.GenreSummary>

    @Query(
        """
        SELECT library_tracks.* FROM visible_library_tracks AS library_tracks
        JOIN library_tracks_fts ON library_tracks.id = library_tracks_fts.trackId
        WHERE library_tracks_fts MATCH :matchQuery
        ORDER BY
            CASE
                WHEN library_tracks.normalizedTitle LIKE :rankQuery THEN 0
                WHEN library_tracks.pinyinTitle LIKE :rankQuery THEN 1
                WHEN library_tracks.normalizedArtist LIKE :rankQuery THEN 2
                WHEN library_tracks.pinyinArtist LIKE :rankQuery THEN 3
                WHEN library_tracks.normalizedAlbum LIKE :rankQuery THEN 4
                ELSE 5
            END,
            library_tracks.title COLLATE NOCASE ASC
        LIMIT :limit
        """,
    )
    suspend fun searchTracksByFts(matchQuery: String, rankQuery: String, limit: Int): List<LibraryTrackEntity>

    suspend fun searchAlbums(query: String, limit: Int): List<AlbumSummary> =
        searchAlbumsIndexed(LibrarySummarySearchQuery.searchAlbums(query, limit))

    @RawQuery(observedEntities = [LibraryAlbumSummaryEntity::class, LibraryTrackEntity::class, LibraryTrackFtsEntity::class, LibraryHiddenTrackEntity::class])
    suspend fun searchAlbumsIndexed(query: SupportSQLiteQuery): List<AlbumSummary>

    suspend fun searchArtists(query: String, limit: Int): List<ArtistSummary> =
        searchArtistsIndexed(LibrarySummarySearchQuery.searchArtists(query, limit))

    @RawQuery(observedEntities = [LibraryArtistSummaryEntity::class, LibraryTrackEntity::class, LibraryTrackFtsEntity::class, LibraryTrackArtistEntity::class, LibraryHiddenTrackEntity::class])
    suspend fun searchArtistsIndexed(query: SupportSQLiteQuery): List<ArtistSummary>

    @RawQuery(observedEntities = [LibraryAlbumSummaryEntity::class, LibraryTrackEntity::class, LibraryTrackFtsEntity::class, LibraryHiddenTrackEntity::class])
    fun pageSearchAlbums(query: SupportSQLiteQuery): PagingSource<Int, AlbumSummary>

    @RawQuery(observedEntities = [LibraryArtistSummaryEntity::class, LibraryTrackEntity::class, LibraryTrackFtsEntity::class, LibraryTrackArtistEntity::class, LibraryHiddenTrackEntity::class])
    fun pageSearchArtists(query: SupportSQLiteQuery): PagingSource<Int, ArtistSummary>

    @Transaction
    suspend fun upsertBatchWithFts(tracks: List<LibraryTrackEntity>) {
        if (tracks.isEmpty()) return
        upsertBatch(tracks)
        upsertFtsBatch(tracks)
    }

    /** Each committed scan batch includes search and both old/new category summaries. */
    @Transaction
    suspend fun upsertScanBatch(tracks: List<LibraryTrackEntity>) {
        if (tracks.isEmpty()) return
        val accumulator = LibrarySummaryKeyAccumulator()
        accumulator.add(tracks.toSummaryKeySet())
        getSummaryKeyRows(tracks.map { it.id }).forEach { accumulator.add(it.toSummaryKeySet()) }
        val keys = accumulator.build()
        upsertBatchWithFts(tracks)
        rebuildLibrarySummariesForKeys(keys.albumKeys, keys.artistKeys, keys.folderKeys, keys.genreKeys)
    }

    @Query("SELECT DISTINCT playlistId FROM library_playlist_tracks WHERE trackId IN (:ids)")
    suspend fun playlistIdsReferencingTracks(ids: List<String>): List<String>

    @Query("DELETE FROM library_playback_stats WHERE trackId IN (:ids)")
    suspend fun deletePlaybackStatsByTrackIds(ids: List<String>)

    @Query("DELETE FROM library_playlist_tracks WHERE trackId IN (:ids)")
    suspend fun deletePlaylistTracksByTrackIds(ids: List<String>)

    @Query(
        """
        UPDATE library_playlists
        SET trackCount = (
            SELECT COUNT(*) FROM library_playlist_tracks WHERE playlistId = library_playlists.id
        )
        WHERE id IN (:ids)
        """,
    )
    suspend fun refreshPlaylistTrackCounts(ids: List<String>)

    @Transaction
    suspend fun deleteScanBatch(ids: List<String>) {
        if (ids.isEmpty()) return
        val accumulator = LibrarySummaryKeyAccumulator()
        getSummaryKeyRows(ids).forEach { accumulator.add(it.toSummaryKeySet()) }
        val keys = accumulator.build()
        val playlistIds = playlistIdsReferencingTracks(ids)
        deleteFavoritesByTrackIds(ids)
        deletePlaybackStatsByTrackIds(ids)
        deletePlaylistTracksByTrackIds(ids)
        if (playlistIds.isNotEmpty()) refreshPlaylistTrackCounts(playlistIds)
        deleteTracksByIds(ids)
        deleteFtsByTrackIds(ids)
        rebuildLibrarySummariesForKeys(keys.albumKeys, keys.artistKeys, keys.folderKeys, keys.genreKeys)
    }

    @Query("INSERT OR REPLACE INTO library_favorites (trackId, favoritedAtEpochMs) SELECT :targetId, MAX(favoritedAtEpochMs) FROM library_favorites WHERE trackId IN (:oldId, :targetId) GROUP BY 'merged'")
    suspend fun mergeFavoriteReference(oldId: String, targetId: String)

    @Query("DELETE FROM library_favorites WHERE trackId IN (:ids)")
    suspend fun deleteFavoritesByTrackIds(ids: List<String>)

    @Query("DELETE FROM library_favorites WHERE trackId = :oldId")
    suspend fun deleteMergedFavorite(oldId: String)

    @Query("INSERT OR REPLACE INTO library_playlist_tracks (playlistId, trackId, position) SELECT playlistId, :targetId, MIN(position) FROM library_playlist_tracks WHERE trackId IN (:oldId, :targetId) GROUP BY playlistId")
    suspend fun mergePlaylistReferences(oldId: String, targetId: String)

    @Query("DELETE FROM library_playlist_tracks WHERE trackId = :oldId")
    suspend fun deleteMergedPlaylistReferences(oldId: String)

    @Query("UPDATE library_playlists SET trackCount = (SELECT COUNT(*) FROM library_playlist_tracks WHERE playlistId = library_playlists.id) WHERE id IN (SELECT playlistId FROM library_playlist_tracks WHERE trackId = :targetId)")
    suspend fun refreshMergedPlaylistCounts(targetId: String)

    @Query("INSERT OR REPLACE INTO library_playback_stats (trackId, playCount, lastPlayedAtEpochMs) SELECT :targetId, SUM(playCount), MAX(lastPlayedAtEpochMs) FROM library_playback_stats WHERE trackId IN (:oldId, :targetId) GROUP BY 'merged'")
    suspend fun mergePlaybackReferences(oldId: String, targetId: String)

    @Query("DELETE FROM library_playback_stats WHERE trackId = :oldId")
    suspend fun deleteMergedPlaybackReference(oldId: String)

    @Query("UPDATE library_tracks SET fingerprint = 'saf:metadata-pending' WHERE id IN (:ids) AND (fingerprint IS NULL OR fingerprint != 'saf:metadata-pending')")
    suspend fun markScanMetadataRetry(ids: List<String>)

    @Query("SELECT * FROM library_bookmarks WHERE trackId = :trackId ORDER BY positionMs, id LIMIT 10001")
    suspend fun scanMergeBookmarks(trackId: String): List<LibraryBookmarkEntity>

    @Query("SELECT * FROM library_tracks WHERE contentUri >= :lower AND contentUri < :upper ORDER BY clipStartMs, id LIMIT 4097")
    suspend fun scanMergeCueTargets(lower: String, upper: String): List<LibraryTrackEntity>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertMergedBookmarks(bookmarks: List<LibraryBookmarkEntity>)

    suspend fun planBookmarkMerge(oldId: String, targetId: String): BookmarkMergePlan? {
        val old = getTrackById(oldId) ?: return null
        val target = getTrackById(targetId) ?: return null
        val originals = scanMergeBookmarks(oldId)
        val direct = bookmarkMergePlan(old, listOf(target), originals)
        if (direct.complete) return direct
        val targets = if (app.echo.android.model.library.CueSheetPolicy.isCueTrackId(target.id)) {
            val prefix = app.echo.android.model.library.CueSheetPolicy.playbackUri(target.contentUri) + "#echo-cue="
            scanMergeCueTargets(prefix, prefix + '\uffff')
        } else listOf(target)
        return bookmarkMergePlan(old, targets, originals)
    }

    @Query("DELETE FROM library_bookmarks WHERE trackId = :oldId")
    suspend fun deleteMergedBookmarks(oldId: String)

    @Query("INSERT OR IGNORE INTO library_hidden_tracks (trackId, title, artist, album, hiddenAtEpochMs) SELECT :targetId, title, artist, album, hiddenAtEpochMs FROM library_hidden_tracks WHERE trackId = :oldId")
    suspend fun mergeHiddenReference(oldId: String, targetId: String)

    @Query("DELETE FROM library_hidden_tracks WHERE trackId = :oldId")
    suspend fun deleteMergedHiddenReference(oldId: String)

    /** Identity and all user-owned references move together, or roll back together. */
    @Transaction
    suspend fun mergeScanDuplicate(oldId: String, targetId: String, expectedBookmarks: BookmarkMergePlan? = null): Boolean {
        if (oldId == targetId) return false
        val old = getTrackById(oldId) ?: return false
        val target = getTrackById(targetId) ?: return false
        val bookmarks = planBookmarkMerge(oldId, targetId) ?: return false
        if (!bookmarks.complete || (expectedBookmarks != null && bookmarks != expectedBookmarks)) return false
        val edited = if ((old.metadataEditedAtEpochMs ?: 0L) > (target.metadataEditedAtEpochMs ?: 0L)) old else target
        val merged = target.copy(artworkUri = target.artworkUri ?: old.artworkUri)
            .withPreservedUserMetadata(edited).withScanMetadata(preserveGroupingFrom = edited)
        mergeHiddenReference(oldId, targetId)
        deleteMergedHiddenReference(oldId)
        mergeFavoriteReference(oldId, targetId)
        deleteMergedFavorite(oldId)
        mergePlaylistReferences(oldId, targetId)
        deleteMergedPlaylistReferences(oldId)
        refreshMergedPlaylistCounts(targetId)
        mergePlaybackReferences(oldId, targetId)
        deleteMergedPlaybackReference(oldId)
        insertMergedBookmarks(bookmarks.moves.map { it.destination })
        deleteMergedBookmarks(oldId)
        upsertScanBatch(listOf(merged))
        mergeRatings(oldId, targetId)
        deleteScanBatch(listOf(oldId))
        return true
    }

    @Transaction
    suspend fun upsertFtsBatch(tracks: List<LibraryTrackEntity>) {
        if (tracks.isEmpty()) return
        tracks.map(LibraryTrackEntity::id)
            .chunked(500)
            .forEach { trackIds -> deleteFtsByTrackIds(trackIds) }
        tracks.map(LibraryTrackEntity::toFtsEntity)
            .chunked(500)
            .forEach { ftsTracks -> insertFtsBatch(ftsTracks) }
    }

    @Transaction
    suspend fun rebuildFts() {
        clearFts()
        getAllTracksForFtsRebuild()
            .chunked(500)
            .forEach { tracks -> insertFtsBatch(tracks.map(LibraryTrackEntity::toFtsEntity)) }
    }

    @Query("UPDATE library_tracks SET lastSeenScanRunId = :scanRunId WHERE id IN (:ids)")
    suspend fun markSeen(ids: List<String>, scanRunId: Long): Int

    @Query("SELECT id FROM library_tracks WHERE source = :source")
    suspend fun getIdsFromSource(source: String): List<String>

    @Query("SELECT id, relativePath FROM library_tracks WHERE source = :source")
    suspend fun getIdPathsFromSource(source: String): List<TrackIdPathRow>

    @Query(
        """
        SELECT id, relativePath FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
        """,
    )
    suspend fun getIdPathsFromRelativePath(source: String, relativePathLike: String): List<TrackIdPathRow>

    @Query(
        """
        SELECT id FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
        """,
    )
    suspend fun getIdsFromRelativePath(source: String, relativePathLike: String): List<String>

    @Query("DELETE FROM library_album_summaries")
    suspend fun clearAlbumSummaries()

    @Query("DELETE FROM library_artist_summaries")
    suspend fun clearArtistSummaries()

    @Query("DELETE FROM library_folder_summaries")
    suspend fun clearFolderSummaries()

    @Query("DELETE FROM library_genre_summaries")
    suspend fun clearGenreSummaries()

    @Query(EchoLibraryDatabase.RebuildAlbumSummariesSql)
    suspend fun insertAlbumSummariesFromTracks()

    @Query(LibraryArtistIndexSql.Rebuild)
    suspend fun insertArtistSummariesFromTracks()

    @Query(EchoLibraryDatabase.RebuildFolderSummariesSql)
    suspend fun insertFolderSummariesFromTracks()

    @Query(EchoLibraryDatabase.RebuildGenreSummariesSql)
    suspend fun insertGenreSummariesFromTracks()

    @Query("SELECT COUNT(*) FROM library_album_summaries")
    suspend fun countAlbumSummaries(): Int

    @Query(
        """
        SELECT albumKey, artistKey, relativePath, source, genreKey, artist
        FROM library_tracks
        WHERE id IN (:ids)
        """,
    )
    suspend fun getSummaryKeyRows(ids: List<String>): List<TrackSummaryKeyRow>

    @Query("DELETE FROM library_album_summaries WHERE albumKey IN (:keys)")
    suspend fun deleteAlbumSummariesByKeys(keys: List<String>): Int

    @Query("DELETE FROM library_artist_summaries WHERE artistKey IN (:keys)")
    suspend fun deleteArtistSummariesByKeys(keys: List<String>): Int

    @Query("DELETE FROM library_folder_summaries WHERE folderKey IN (:keys)")
    suspend fun deleteFolderSummariesByKeys(keys: List<String>): Int

    @Query("DELETE FROM library_genre_summaries WHERE genreKey IN (:keys)")
    suspend fun deleteGenreSummariesByKeys(keys: List<String>): Int

    @Query(EchoLibraryDatabase.RebuildAlbumSummariesForLocalKeysSql)
    suspend fun insertAlbumSummariesForLocalKeys(keys: List<String>)

    @Query(EchoLibraryDatabase.RebuildAlbumSummariesForRemoteKeysSql)
    suspend fun insertAlbumSummariesForRemoteKeys(sources: List<String>, keys: List<String>)

    @Query(LibraryArtistIndexSql.RebuildForKeys)
    suspend fun insertArtistSummariesForKeys(keys: List<String>)

    @Query(EchoLibraryDatabase.RebuildFolderSummariesForKeysSql)
    suspend fun insertFolderSummariesForKeys(keys: List<String>)

    @Query(EchoLibraryDatabase.RebuildGenreSummariesForKeysSql)
    suspend fun insertGenreSummariesForKeys(keys: List<String>)

    @Transaction
    suspend fun rebuildLibrarySummaries() {
        clearAlbumSummaries()
        clearArtistSummaries()
        clearFolderSummaries()
        clearGenreSummaries()
        insertAlbumSummariesFromTracks()
        insertArtistSummariesFromTracks()
        insertFolderSummariesFromTracks()
        insertGenreSummariesFromTracks()
    }

    @Transaction
    suspend fun rebuildLibrarySummariesForKeys(
        albumKeys: Collection<String>,
        artistKeys: Collection<String>,
        folderKeys: Collection<String>,
        genreKeys: Collection<String> = emptyList(),
    ) {
        albumKeys.distinct().chunked(SUMMARY_KEY_BATCH_SIZE).forEach { chunk ->
            deleteAlbumSummariesByKeys(chunk)
            // Keys match the summary-key shapes from toSummaryKeySet: bare albumKey for
            // local rows, "remote||<source>||<albumKey>" otherwise. Splitting keeps both
            // rebuild statements on the (source, albumKey) index.
            val localKeys = ArrayList<String>(chunk.size)
            val remoteBySource = LinkedHashMap<String, MutableList<String>>()
            chunk.forEach { key ->
                val parts = key.takeIf { it.startsWith(EchoLibraryDatabase.RemoteSummaryKeyPrefix) }
                    ?.split("||", limit = 3)
                val source = parts?.getOrNull(1)
                if (parts != null && parts.size == 3 && source != null && LibraryScanPolicy.isRemoteLibrarySource(source)) {
                    remoteBySource.getOrPut(source) { ArrayList() }.add(parts[2])
                } else {
                    localKeys.add(key)
                }
            }
            if (localKeys.isNotEmpty()) insertAlbumSummariesForLocalKeys(localKeys)
            remoteBySource.forEach { (source, keys) -> insertAlbumSummariesForRemoteKeys(listOf(source), keys) }
        }
        artistKeys.distinct().chunked(SUMMARY_KEY_BATCH_SIZE).forEach { chunk ->
            deleteArtistSummariesByKeys(chunk)
            insertArtistSummariesForKeys(chunk)
        }
        folderKeys.distinct().chunked(SUMMARY_KEY_BATCH_SIZE).forEach { chunk ->
            deleteFolderSummariesByKeys(chunk)
            insertFolderSummariesForKeys(chunk)
        }
        genreKeys.distinct().chunked(SUMMARY_KEY_BATCH_SIZE).forEach { chunk ->
            deleteGenreSummariesByKeys(chunk)
            insertGenreSummariesForKeys(chunk)
        }
    }

    @Query("SELECT id FROM library_tracks WHERE source = :source AND lastSeenScanRunId != :scanRunId")
    suspend fun getMissingTrackIdsFromSource(source: String, scanRunId: Long): List<String>

    @Query("DELETE FROM library_tracks WHERE source = :source AND lastSeenScanRunId != :scanRunId")
    suspend fun deleteMissingFromSource(source: String, scanRunId: Long): Int

    @Query("DELETE FROM library_tracks_fts WHERE trackId IN (SELECT id FROM library_tracks WHERE source IN ('mediastore', 'saf'))")
    suspend fun clearLocalTrackFts()

    @Query("DELETE FROM library_tracks WHERE source IN ('mediastore', 'saf')")
    suspend fun clearLocalTracks()

    /** Keep user-owned references so a later scan can reconnect the same track IDs. */
    @Transaction
    suspend fun clearLocalLibraryIndex() {
        clearLocalTrackFts()
        clearLocalTracks()
        rebuildLibrarySummaries()
    }

    @Query("SELECT id, contentUri FROM library_tracks WHERE source = 'mediastore' OR source = 'saf'")
    suspend fun localTrackLocations(): List<TrackIdUriRow>

    @Query(
        """
        SELECT id, fingerprint FROM library_tracks
        WHERE (source = 'mediastore' OR source = 'saf')
          AND fingerprint IS NOT NULL AND trim(fingerprint) != ''
        """,
    )
    suspend fun localTrackFingerprints(): List<TrackIdFingerprintRow>

    @Query("DELETE FROM library_tracks WHERE id IN (:trackIds)")
    suspend fun deleteTracksByIds(trackIds: List<String>): Int

    @Query(
        """
        SELECT id FROM library_tracks
        WHERE source = :source
          AND lastSeenScanRunId != :scanRunId
          AND id LIKE 'mediastore:%'
        """,
    )
    suspend fun getMissingNativeMediaStoreTrackIds(source: String, scanRunId: Long): List<String>

    @Query(
        """
        DELETE FROM library_tracks
        WHERE source = :source
          AND lastSeenScanRunId != :scanRunId
          AND id LIKE 'mediastore:%'
        """,
    )
    suspend fun deleteMissingNativeMediaStoreTracks(source: String, scanRunId: Long): Int

    @Query(
        """
        SELECT id FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
          AND lastSeenScanRunId != :scanRunId
          AND id LIKE 'saf:%'
        """,
    )
    suspend fun getMissingSafTrackIdsFromRelativePath(
        source: String,
        relativePathLike: String,
        scanRunId: Long,
    ): List<String>

    @Query(
        """
        DELETE FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
          AND lastSeenScanRunId != :scanRunId
          AND id LIKE 'saf:%'
        """,
    )
    suspend fun deleteMissingSafTracksFromRelativePath(
        source: String,
        relativePathLike: String,
        scanRunId: Long,
    ): Int

    @Query(
        """
        SELECT id FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
          AND lastSeenScanRunId != :scanRunId
        """,
    )
    suspend fun getMissingTrackIdsFromRelativePath(
        source: String,
        relativePathLike: String,
        scanRunId: Long,
    ): List<String>

    @Query(
        """
        DELETE FROM library_tracks
        WHERE source = :source
          AND relativePath LIKE :relativePathLike ESCAPE '\'
          AND lastSeenScanRunId != :scanRunId
        """,
    )
    suspend fun deleteMissingFromRelativePath(
        source: String,
        relativePathLike: String,
        scanRunId: Long,
    ): Int
}

private const val SUMMARY_KEY_BATCH_SIZE = 400
