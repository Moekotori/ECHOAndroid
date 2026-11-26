package app.echo.android.data

import app.echo.android.model.library.CueSheet
import app.echo.android.model.library.CueSheetPolicy
import app.echo.android.model.library.LibraryScanOptions
import kotlinx.coroutines.CancellationException
import android.content.ContentResolver
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import java.io.IOException
import androidx.core.database.getIntOrNull
import androidx.core.database.getLongOrNull
import androidx.core.database.getStringOrNull
import kotlinx.coroutines.ensureActive
import kotlin.coroutines.coroutineContext

class MediaStoreTrackScanner(
    context: Context,
) {
    private val appContext = context.applicationContext
    private val contentResolver: ContentResolver = appContext.contentResolver
    private val localArtworkStore = LocalArtworkStore(java.io.File(appContext.filesDir, "local-library-artwork"))

    private var folderArtwork = FolderArtworkResolver(contentResolver, ::persistLocalArtwork)

    internal fun persistLocalArtwork(bytes: ByteArray?): String? = localArtworkStore.store(bytes)

    internal suspend fun pruneLocalArtwork(dao: LibraryTrackDao) {
        if (localArtworkStore.exists()) localArtworkStore.prune(dao.getLocalFileArtworkUris().toSet())
    }
    internal val rejectedFileCache by lazy { LocalScanFilterCache(java.io.File(appContext.cacheDir, "scan-rejected-v1.json")) }
    private var includeSampleRateColumn =
        LibraryScanPolicy.mediaStoreSampleRateColumnAvailable(Build.VERSION.SDK_INT)
    private var includeChangeProbePathColumns = true

    suspend fun scanAudio(
        batchSize: Int = DefaultBatchSize,
        relativePathPrefix: String? = null,
        existingTracks: Map<String, TrackFingerprint> = emptyMap(),
        readSampleRate: Boolean = true,
        refreshCueMetadata: Boolean = false,
        options: LibraryScanOptions = LibraryScanOptions(0L, 0L, false, false),
        rejectedFiles: LocalScanFilterCache? = null,
        onSkipped: suspend () -> Unit = {},
        onSkippedDetail: suspend (app.echo.android.model.library.LibraryScanSkippedItem) -> Unit = {},
        onTotalCount: suspend (Int?) -> Unit = {},
        onUnchangedIds: suspend (List<String>) -> Unit = {},
        onRetryIds: suspend (List<String>) -> Unit = {},
        cueCache: CueScanCache? = null,
        onFolderArtwork: suspend (List<String>, String) -> Unit = { _, _ -> },
        removeExcludedFromLibrary: Boolean = true,
        onBatch: suspend (List<LibraryTrackEntity>) -> Unit,
        onProgress: suspend (scannedCount: Int, currentTrack: LibraryTrackEntity?) -> Unit,
    ): MediaStoreScanOutcome {
        val normalizedRelativePath = normalizeRelativePathPrefix(relativePathPrefix)
        val collections = audioCollections(normalizedRelativePath)
        if (collections.isEmpty()) {
            return MediaStoreScanOutcome(scannedCount = 0, querySucceeded = false)
        }
        val (selection, selectionArgs) = audioSelection(normalizedRelativePath)
        folderArtwork = FolderArtworkResolver(contentResolver, ::persistLocalArtwork)
        val safeBatchSize = batchSize.coerceAtLeast(1)
        val cueCatalog = MediaStoreCueCatalog.load(contentResolver, normalizedRelativePath)
        val cueSheets = cueCatalog.byKey
        val cueChildrenByBase = LibraryScanPolicy.cueChildrenByBase(existingTracks.keys)
        fun alreadyImported(baseId: String): Boolean =
            baseId in existingTracks || cueChildrenByBase[baseId].orEmpty().isNotEmpty()
        val fileIdentities = LocalFileDuplicateIndex.builder<String> { it }
        val audioNamesByFolder = HashMap<String, HashSet<String>>()
        val cueAudioFolders = cueCatalog.files.mapTo(HashSet()) { it.folder }
        val batch = ArrayList<LibraryTrackEntity>(safeBatchSize)
        var scannedCount = 0
        var metadataReadFailures = 0
        var estimatedTotal = 0
        var querySucceeded = false
        var embeddedCueReadFailed = cueCatalog.discoveryFailed || cueCatalog.uncertainFolders.isNotEmpty()

        fun rememberAudio(relativePath: String?, fileName: String?) {
            if (cueCatalog.files.isEmpty()) return
            val name = fileName?.takeIf { it.isNotBlank() } ?: return
            val folder = relativePath.orEmpty().replace('\\', '/').trim('/')
            if (folder !in cueAudioFolders) return
            audioNamesByFolder.getOrPut(folder) { HashSet() }.add(name)
        }

        val pendingFolderCovers = linkedMapOf<String, MutableList<String>>()
        var pendingFolderCoverCount = 0
        suspend fun flushFolderCovers() {
            pendingFolderCovers.forEach { (uri, ids) -> ids.chunked(256).forEach { onFolderArtwork(it, uri) } }
            pendingFolderCovers.clear(); pendingFolderCoverCount = 0
        }
        suspend fun rememberFolderCover(ids: List<String>, relative: String?, audioName: String?) {
            val uri = folderArtwork.primaryDirectory(relative, audioName) ?: return
            pendingFolderCovers.getOrPut(uri) { ArrayList() }.addAll(ids)
            pendingFolderCoverCount += ids.size
            if (pendingFolderCoverCount >= 256) flushFolderCovers()
        }

        suspend fun flushBatch() {
            if (batch.isEmpty()) return
            onBatch(batch.toList())
            batch.clear()
        }

        suspend fun preserveFailedCue(baseId: String) {
            embeddedCueReadFailed = true
            val ids = CueScanState.preservedIds(baseId, baseId in existingTracks, cueChildrenByBase[baseId].orEmpty())
            onUnchangedIds(ids)
            onRetryIds(ids)
            scannedCount++
            onProgress(scannedCount, null)
        }

        suspend fun consumeFullListing(listing: Cursor, collection: MediaStoreCollection): Boolean {
            var complete = true
            val columns = MediaStoreColumns.from(listing)
            while (listing.moveToNext()) {
                coroutineContext.ensureActive()
                val parsed = runCatching {
                    val row = listing.toAudioRow(collection, columns)
                    if (options.explicitRejection(row.relativePath, row.fileName) != null) {
                        val trackId = row.libraryId()
                        if (existingTracks[trackId] != null && !removeExcludedFromLibrary) {
                            onUnchangedIds(listOf(trackId))
                            scannedCount++
                            onProgress(scannedCount, null)
                        } else {
                            scannedCount++
                            onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(options.rejectionReason(row.durationMs, row.sizeBytes, row.relativePath, row.fileName) ?: app.echo.android.model.library.LibraryScanSkipReason.Duration, row.fileName.orEmpty(), row.relativePath))
                            onProgress(scannedCount, null)
                        }
                        null
                    } else if (!options.acceptsFileFormat(row.fileName, alreadyImported(row.libraryId()))) {
                        scannedCount++
                        onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(app.echo.android.model.library.LibraryScanSkipReason.Format, row.fileName.orEmpty(), row.relativePath))
                        onProgress(scannedCount, null)
                        null
                    } else if (!alreadyImported(row.libraryId()) && !options.accepts(row.durationMs, row.sizeBytes, null)) {
                        rejectedFiles?.remember(row.contentUri, row.sizeBytes, row.dateModifiedSeconds, row.durationMs)
                        scannedCount++
                        onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(options.rejectionReason(row.durationMs, row.sizeBytes, row.relativePath, row.fileName) ?: app.echo.android.model.library.LibraryScanSkipReason.Duration, row.fileName.orEmpty(), row.relativePath))
                        onProgress(scannedCount, null)
                        null
                    } else row.toTrackEntity(existingTracks, readSampleRate) to row.fileName
                }.onFailure { error ->
                    complete = false
                    Log.w(TAG, "Skipping unreadable MediaStore audio row.", error)
                }.getOrNull() ?: continue
                val (track, fileName) = parsed
                if (track.fingerprint == LibraryScanPolicy.PendingDocumentMetadataFingerprint) {
                    metadataReadFailures++
                    if (cueChildrenByBase[track.id].orEmpty().isNotEmpty() || CueScanState.isWholeFileCue(existingTracks[track.id]?.fingerprint)) {
                        preserveFailedCue(track.id)
                        continue
                    }
                }
                rememberAudio(track.relativePath, fileName)
                val expansion = expandCueTracks(track, fileName, cueSheets, cueCatalog.isUncertain(track.relativePath) &&
                    (track.id in existingTracks || cueChildrenByBase[track.id].orEmpty().isNotEmpty()))
                if (expansion is CueExpansion.ReadFailed) { preserveFailedCue(track.id); continue }
                cueCache?.remember(track.cueSourceFacts(), fileName?.let { cueSheets[cueFolderKey(track.relativePath.orEmpty(), it)] },
                    (expansion as CueExpansion.Success).tracks)
                fileIdentities.add(track.relativePath, track.sizeBytes, track.dateModifiedSeconds, fileName, track.id)
                (expansion as CueExpansion.Success).tracks.forEach { item ->
                    batch += item
                    scannedCount += 1
                    onProgress(scannedCount, item)
                    if (batch.size >= safeBatchSize) {
                        flushBatch()
                    }
                }
            }
            return complete
        }

        suspend fun scanFallbackFiles(
            collection: MediaStoreCollection,
            volumeScope: MediaStoreVolumeScope,
            relativePathPrefix: String?,
        ) {
            val filesUri = fallbackFilesUri(collection.volumeName) ?: return
            val (selection, selectionArgs) = fallbackFilesSelection(relativePathPrefix)
            val cursor = try {
                contentResolver.queryForLibraryScan(filesUri, fallbackFilesProjection(), selection, selectionArgs, null)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: RuntimeException) {
                null
            }
            if (cursor == null) {
                val keep = existingTracks.values.mapNotNull { fingerprint ->
                    fingerprint.id.takeIf { id ->
                        LibraryScanPolicy.isMediaStoreFileId(id) &&
                            LibraryScanPolicy.mediaStoreRowWithinVolumeScopes(
                                relativePath = fingerprint.relativePath,
                                scopes = listOf(volumeScope),
                            )
                    }
                }
                if (keep.isNotEmpty()) { onUnchangedIds(keep); onRetryIds(keep) }
                return
            }
            cursor.use { listing ->
                estimatedTotal += listing.count.coerceAtLeast(0)
                onTotalCount(estimatedTotal.takeIf { it > 0 })
                val idIndex = listing.getColumnIndexOrThrow(MediaStore.Files.FileColumns._ID)
                val nameIndex = listing.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DISPLAY_NAME)
                val mimeIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.MIME_TYPE)
                val sizeIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.SIZE)
                val modifiedIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.DATE_MODIFIED)
                val pathIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.RELATIVE_PATH)
                while (listing.moveToNext()) {
                    coroutineContext.ensureActive()
                    val name = listing.getStringOrNull(nameIndex) ?: continue
                    val mime = if (mimeIndex >= 0) listing.getStringOrNull(mimeIndex) else null
                    if (!LocalAudioFileTypes.isSupported(name, mime)) continue
                    val mediaId = listing.getLong(idIndex)
                    val row = MediaStoreAudioRow(
                        mediaId = mediaId,
                        fileName = name,
                        contentUri = Uri.withAppendedPath(filesUri, mediaId.toString()).toString(),
                        title = name.substringBeforeLast('.', name),
                        artist = canonicalUnknownArtist(),
                        album = null,
                        albumArtist = null,
                        albumId = null,
                        durationMs = 0L,
                        trackNumber = null,
                        discNumber = null,
                        year = null,
                        mimeType = LocalAudioFileTypes.resolvedMimeType(name, mime),
                        sizeBytes = if (sizeIndex >= 0) listing.getLongOrNull(sizeIndex) ?: 0L else 0L,
                        sampleRateHz = null,
                        dateModifiedSeconds = if (modifiedIndex >= 0) listing.getLongOrNull(modifiedIndex) ?: 0L else 0L,
                        relativePath = if (pathIndex >= 0) {
                            LibraryScanPolicy.mediaStoreRelativePathForVolume(
                                volumeName = collection.volumeName,
                                mediaStoreRelativePath = listing.getStringOrNull(pathIndex),
                            )
                        } else {
                            null
                        },
                        idPrefix = LibraryScanPolicy.MediaStoreFileIdPrefix,
                    )
                    val trackId = row.libraryId()
                    val cached = if (options.explicitRejection(row.relativePath, row.fileName) == null) cueCache?.reuse(
                        cueSourceFacts(trackId, row.contentUri, row.sizeBytes, row.dateModifiedSeconds, row.relativePath, row.fileName),
                        row.fileName?.let { cueSheets[cueFolderKey(row.relativePath.orEmpty(), it)] }, existingTracks,
                        cueCatalog.isUncertain(row.relativePath),
                    ) else null
                    if (cached != null) {
                        rememberAudio(row.relativePath, row.fileName)
                        rememberFolderCover(cached, row.relativePath, row.fileName)
                        fileIdentities.add(row.relativePath, row.sizeBytes, row.dateModifiedSeconds, row.fileName, trackId)
                        onUnchangedIds(cached)
                        scannedCount++
                        onProgress(scannedCount, null)
                        continue
                    }
                    val existingFile = existingTracks[trackId]
                    if (
                        existingFile != null && !CueScanState.isWholeFileCue(existingFile.fingerprint) &&
                        !cueCatalog.isUncertain(row.relativePath) && !hasCueSheet(row.relativePath, row.fileName, cueSheets) &&
                        !(refreshCueMetadata) &&
                        LibraryScanPolicy.isMediaStoreRowUnchanged(
                            existing = existingFile,
                            dateModifiedSeconds = row.dateModifiedSeconds,
                            sizeBytes = row.sizeBytes,
                            relativePath = row.relativePath,
                            fileName = row.fileName,
                        )
                    ) {
                        val excluded = options.explicitRejection(row.relativePath, row.fileName) != null
                        if (excluded && removeExcludedFromLibrary) {
                            scannedCount++
                            onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(options.rejectionReason(row.durationMs, row.sizeBytes, row.relativePath, row.fileName) ?: app.echo.android.model.library.LibraryScanSkipReason.Duration, row.fileName.orEmpty(), row.relativePath))
                            onProgress(scannedCount, null)
                        } else {
                            fileIdentities.add(
                                row.relativePath,
                                row.sizeBytes,
                                row.dateModifiedSeconds,
                                row.fileName,
                                trackId,
                            )
                            onUnchangedIds(listOf(trackId))
                            scannedCount++
                            onProgress(scannedCount, null)
                        }
                        continue
                    }
                    val parsed = runCatching {
                        if (options.explicitRejection(row.relativePath, row.fileName) != null) {
                            val trackId = row.libraryId()
                            if (existingTracks[trackId] != null && !removeExcludedFromLibrary) {
                                onUnchangedIds(listOf(trackId))
                                scannedCount++
                                onProgress(scannedCount, null)
                            } else {
                                scannedCount++
                                onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(options.rejectionReason(row.durationMs, row.sizeBytes, row.relativePath, row.fileName) ?: app.echo.android.model.library.LibraryScanSkipReason.Duration, row.fileName.orEmpty(), row.relativePath))
                                onProgress(scannedCount, null)
                            }
                            null
                        } else if (!options.acceptsFileFormat(row.fileName, alreadyImported(row.libraryId()))) {
                            scannedCount++
                            onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(app.echo.android.model.library.LibraryScanSkipReason.Format, row.fileName.orEmpty(), row.relativePath))
                            onProgress(scannedCount, null)
                            null
                        } else if (!alreadyImported(row.libraryId()) &&
                            !options.accepts(row.durationMs, row.sizeBytes, null)
                        ) {
                            rejectedFiles?.remember(
                                row.contentUri,
                                row.sizeBytes,
                                row.dateModifiedSeconds,
                                row.durationMs,
                            )
                            scannedCount++
                            onSkipped()
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(options.rejectionReason(row.durationMs, row.sizeBytes, row.relativePath, row.fileName) ?: app.echo.android.model.library.LibraryScanSkipReason.Duration, row.fileName.orEmpty(), row.relativePath))
                            onProgress(scannedCount, null)
                            null
                        } else {
                            row.toTrackEntity(existingTracks, readSampleRate)
                        }
                    }.onFailure { error ->
                        Log.w(TAG, "Skipping unreadable MediaStore file audio row.", error)
                    }.getOrNull() ?: continue
                    if (parsed.fingerprint == LibraryScanPolicy.PendingDocumentMetadataFingerprint) {
                        metadataReadFailures++
                        if (cueChildrenByBase[parsed.id].orEmpty().isNotEmpty() || CueScanState.isWholeFileCue(existingTracks[parsed.id]?.fingerprint)) {
                            preserveFailedCue(parsed.id)
                            continue
                        }
                    }
                    rememberAudio(parsed.relativePath, row.fileName)
                    val expansion = expandCueTracks(parsed, row.fileName, cueSheets, cueCatalog.isUncertain(parsed.relativePath) &&
                        (parsed.id in existingTracks || cueChildrenByBase[parsed.id].orEmpty().isNotEmpty()))
                    if (expansion is CueExpansion.ReadFailed) { preserveFailedCue(parsed.id); continue }
                    cueCache?.remember(parsed.cueSourceFacts(), row.fileName?.let { cueSheets[cueFolderKey(parsed.relativePath.orEmpty(), it)] },
                        (expansion as CueExpansion.Success).tracks)
                    fileIdentities.add(parsed.relativePath, parsed.sizeBytes, parsed.dateModifiedSeconds, row.fileName, parsed.id)
                    (expansion as CueExpansion.Success).tracks.forEach { item ->
                        batch += item
                        scannedCount += 1
                        onProgress(scannedCount, item)
                        if (batch.size >= safeBatchSize) flushBatch()
                    }
                }
            }
        }

        // 只有全部查询成功的卷才算"完整扫过":null 游标(卷 provider 短暂不可用等)
        // 会让该卷缺席 seenIds,若仍计入完整卷,清理阶段就会把整卷曲目误删
        val completeVolumeScopes = ArrayList<MediaStoreVolumeScope>()
        for (collection in collections) {
            coroutineContext.ensureActive()
            val volumeScope = LibraryScanPolicy.mediaStoreVolumeScope(collection.volumeName)
            if (existingTracks.isEmpty() && rejectedFiles?.hasEntries() != true) {
                // 首扫:直接全列拉取
                val cursor = queryAudioListing(collection, selection, selectionArgs) ?: continue
                querySucceeded = true
                val complete = cursor.use { listing ->
                    estimatedTotal += listing.count.coerceAtLeast(0)
                    onTotalCount(estimatedTotal.takeIf { it > 0 })
                    consumeFullListing(listing, collection)
                }
                if (complete) completeVolumeScopes += volumeScope
                scanFallbackFiles(collection, volumeScope, relativePathPrefix)
                continue
            }
            // 增量:先用 _ID/DATE_MODIFIED/SIZE 轻量游标与库内快照比对,
            // 带上路径列以便排除目录在探针阶段剪枝,不必再拉全列。
            // 未变行只上报 id(供删除检测),只有变化/新增行才做全列拉取和指纹重算。
            val probe = queryChangeProbe(collection, selection, selectionArgs) ?: continue
            querySucceeded = true
            val changedMediaIds = ArrayList<Long>()
            probe.use { listing ->
                estimatedTotal += listing.count.coerceAtLeast(0)
                onTotalCount(estimatedTotal.takeIf { it > 0 })
                val idIndex = listing.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val modifiedIndex = listing.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
                val sizeIndex = listing.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val relativePathIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    listing.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
                } else {
                    -1
                }
                val volumeNameIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    listing.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME)
                } else {
                    -1
                }
                @Suppress("DEPRECATION")
                val dataIndex = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    listing.getColumnIndex(MediaStore.Audio.Media.DATA)
                } else {
                    -1
                }
                val displayNameIndex = listing.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                val unchangedIds = ArrayList<String>()
                while (listing.moveToNext()) {
                    coroutineContext.ensureActive()
                    val mediaId = listing.getLong(idIndex)
                    val trackId = "${LibraryScanPolicy.MediaStoreNativeIdPrefix}$mediaId"
                    val cueIds = cueChildrenByBase[trackId].orEmpty()
                    val sizeBytes = listing.getLongOrNull(sizeIndex) ?: 0L
                    val dateModifiedSeconds = listing.getLongOrNull(modifiedIndex) ?: 0L
                    val rejectedByCache = existingTracks[trackId] == null && rejectedFiles?.shouldSkip(
                        Uri.withAppendedPath(collection.uri, mediaId.toString()).toString(),
                        sizeBytes, dateModifiedSeconds, options,
                    ) == true
                    val fileName = if (displayNameIndex >= 0) listing.getStringOrNull(displayNameIndex) else null
                    val relativePath = listing.probeRelativePath(
                        collectionVolumeName = collection.volumeName,
                        relativePathIndex = relativePathIndex,
                        volumeNameIndex = volumeNameIndex,
                        dataIndex = dataIndex,
                    )
                    rememberAudio(relativePath, fileName)
                    val hasSheet = hasCueSheet(relativePath, fileName, cueSheets)
                    val cached = if (options.explicitRejection(relativePath, fileName) == null) cueCache?.reuse(
                        cueSourceFacts(trackId, Uri.withAppendedPath(collection.uri, mediaId.toString()).toString(), sizeBytes,
                            dateModifiedSeconds, relativePath, fileName),
                        fileName?.let { cueSheets[cueFolderKey(relativePath.orEmpty(), it)] }, existingTracks,
                        cueCatalog.isUncertain(relativePath),
                    ) else null
                    if (cached != null) {
                        fileIdentities.add(relativePath, sizeBytes, dateModifiedSeconds, fileName, trackId)
                        rememberFolderCover(cached, relativePath, fileName)
                        unchangedIds += cached
                        scannedCount++
                        continue
                    }
                    when (
                        LibraryScanPolicy.classifyMediaStoreProbeRow(
                            existing = existingTracks[trackId] ?: cueIds.firstOrNull()?.let(existingTracks::get),
                            relativePath = relativePath,
                            dateModifiedSeconds = dateModifiedSeconds,
                            sizeBytes = sizeBytes,
                            options = options,
                            rejectedByCache = rejectedByCache,
                            fileName = fileName,
                            removeExcludedFromLibrary = removeExcludedFromLibrary,
                        )
                    ) {
                        MediaStoreProbeAction.SkipRejected -> {
                            scannedCount++
                            onSkipped()
                            val reason = options.rejectionReason(0, sizeBytes, relativePath, fileName)
                                ?: if (!options.acceptsFileFormat(fileName.orEmpty(), false)) app.echo.android.model.library.LibraryScanSkipReason.Format
                                else app.echo.android.model.library.LibraryScanSkipReason.Duration
                            onSkippedDetail(app.echo.android.model.library.LibraryScanSkippedItem(reason, fileName.orEmpty(), relativePath))
                        }
                        MediaStoreProbeAction.RememberSeen -> {
                            val remembered = LibraryScanPolicy.rememberUnchangedCueIds(
                                trackId = trackId,
                                cueChildIds = cueIds,
                                hasCueSheet = hasSheet || cueCatalog.isUncertain(relativePath) || CueScanState.isWholeFileCue(existingTracks[trackId]?.fingerprint) || (refreshCueMetadata),
                            )
                            if (remembered == null) {
                                changedMediaIds += mediaId
                            } else {
                                fileIdentities.add(relativePath, sizeBytes, dateModifiedSeconds, fileName, trackId)
                                unchangedIds += remembered
                                rememberFolderCover(remembered, relativePath, fileName)
                                scannedCount += 1
                            }
                        }
                        MediaStoreProbeAction.FetchFull -> changedMediaIds += mediaId
                    }
                }
                if (unchangedIds.isNotEmpty()) {
                    onUnchangedIds(unchangedIds)
                    onProgress(scannedCount, null)
                }
            }
            var volumeComplete = true
            for (chunk in changedMediaIds.chunked(IdChunkSize)) {
                coroutineContext.ensureActive()
                val placeholders = chunk.joinToString(",") { "?" }
                val chunkSelection =
                    "$selection AND ${MediaStore.Audio.Media._ID} IN ($placeholders)"
                val chunkArgs = (selectionArgs ?: emptyArray()) +
                    chunk.map(Long::toString)
                val cursor = queryAudioListing(collection, chunkSelection, chunkArgs)
                if (cursor == null) {
                    volumeComplete = false
                    continue
                }
                if (!cursor.use { listing -> consumeFullListing(listing, collection) }) {
                    volumeComplete = false
                }
            }
            if (volumeComplete) {
                completeVolumeScopes += volumeScope
            }
            scanFallbackFiles(collection, volumeScope, relativePathPrefix)
        }
        if (!querySucceeded) {
            return MediaStoreScanOutcome(scannedCount = 0, querySucceeded = false)
        }
        flushBatch()
        flushFolderCovers()
        onProgress(scannedCount, null)
        val unmatchedCueCount = cueCatalog.files.count { file ->
            file.sheet.forDirectoryAudio(audioNamesByFolder[file.folder].orEmpty(), file.fileName).isEmpty()
        }
        return MediaStoreScanOutcome(
            scannedCount = scannedCount,
            // 至少有一卷完整读完就可以清理那一卷。失败的卷不在 completeVolumeScopes 里，不会被删。
            querySucceeded = completeVolumeScopes.isNotEmpty(),
            completeVolumeScopes = completeVolumeScopes,
            failedReadCount = collections.size - completeVolumeScopes.size + metadataReadFailures + if (embeddedCueReadFailed) 1 else 0,
            unmatchedCueCount = unmatchedCueCount,
            fileIdentities = fileIdentities.build(),
        )
    }

    /** Resolve actual filenames and paths from MediaStore; titles are editable tags, not filenames. */
    suspend fun documentTreeDuplicateKeys(
        existing: Collection<TrackFingerprint>,
        readMetadata: Boolean = true,
        onUnresolvedIds: (List<String>) -> Unit = {},
    ): LocalFileDuplicateIndex<LibraryTrackEntity> {
        val identities = LocalFileDuplicateIndex.builder<LibraryTrackEntity> { it.id }
        val fingerprints = existing.associateBy { it.id }
        resolveAudioDuplicateKeys(
            tracks = existing.filter { LibraryScanPolicy.isMediaStoreAudioTrackId(it.id) },
            fingerprints = fingerprints,
            identities = identities,
            readMetadata = readMetadata,
            onUnresolvedIds = onUnresolvedIds,
        )
        resolveFileDuplicateKeys(
            tracks = existing.filter { LibraryScanPolicy.isMediaStoreFileTrackId(it.id) },
            fingerprints = fingerprints,
            identities = identities,
            readMetadata = readMetadata,
            onUnresolvedIds = onUnresolvedIds,
        )
        return identities.build()
    }

    private suspend fun resolveAudioDuplicateKeys(
        tracks: List<TrackFingerprint>,
        fingerprints: Map<String, TrackFingerprint>,
        identities: LocalFileDuplicateIndex.Builder<LibraryTrackEntity>,
        readMetadata: Boolean,
        onUnresolvedIds: (List<String>) -> Unit,
    ) {
        val grouped = tracks.groupBy { track ->
            CueSheetPolicy.playbackUri(track.contentUri).substringBeforeLast('/')
        }
        for ((collectionUri, group) in grouped) {
            val collection = runCatching {
                MediaStoreCollection(Uri.parse(collectionUri), volumeNameFromMediaCollection(collectionUri))
            }.getOrNull()
            if (collection == null) {
                onUnresolvedIds(group.map { it.id })
                continue
            }
            val byNumeric = groupByNumericId(group, onUnresolvedIds)
            for (chunk in byNumeric.keys.chunked(IdChunkSize)) {
                coroutineContext.ensureActive()
                val chunkTracks = chunk.flatMap { byNumeric[it].orEmpty() }
                try {
                    val args = chunk.toTypedArray()
                    val cursor = contentResolver.queryForLibraryScan(
                        collection.uri,
                        projection().filterNot { it == SampleRateColumn }.toTypedArray(),
                        "${MediaStore.Audio.Media._ID} IN (${args.joinToString(",") { "?" }})",
                        args,
                        null,
                    )
                    if (cursor == null) {
                        onUnresolvedIds(chunkTracks.map { it.id })
                        continue
                    }
                    val found = HashSet<String>()
                    cursor.use {
                        val columns = MediaStoreColumns.from(cursor)
                        val nameIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                        while (cursor.moveToNext()) {
                            coroutineContext.ensureActive()
                            val row = cursor.toAudioRow(collection, columns)
                            val numeric = row.mediaId.toString()
                            found += numeric
                            val name = cursor.getStringOrNull(nameIndex)
                            if (LibraryScanPolicy.localFileIdentity(row.relativePath, name) == null) {
                                onUnresolvedIds(byNumeric[numeric].orEmpty().map { it.id })
                                continue
                            }
                            identities.add(
                                relativePath = row.relativePath,
                                sizeBytes = row.sizeBytes,
                                dateModifiedSeconds = row.dateModifiedSeconds,
                                displayName = name,
                                value = row.toTrackEntity(
                                    fingerprintsForBase(fingerprints, byNumeric[numeric].orEmpty(), row.libraryId()),
                                    readSampleRate = false,
                                    readMetadata = readMetadata,
                                ),
                            )
                        }
                    }
                    val missing = chunkTracks
                        .filter { LibraryScanPolicy.mediaStoreNumericId(it.id) !in found }
                        .map { it.id }
                    if (missing.isNotEmpty()) onUnresolvedIds(missing)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: RuntimeException) {
                    // SAF access is sufficient for a folder scan; uncertain identity never authorizes deduplication.
                    onUnresolvedIds(chunkTracks.map { it.id })
                    Log.w(TAG, "Cannot resolve MediaStore file identities; retaining SAF files.", error)
                }
            }
        }
    }

    private suspend fun resolveFileDuplicateKeys(
        tracks: List<TrackFingerprint>,
        fingerprints: Map<String, TrackFingerprint>,
        identities: LocalFileDuplicateIndex.Builder<LibraryTrackEntity>,
        readMetadata: Boolean,
        onUnresolvedIds: (List<String>) -> Unit,
    ) {
        val grouped = tracks.groupBy { track ->
            CueSheetPolicy.playbackUri(track.contentUri).substringBeforeLast('/')
        }
        for ((collectionUri, group) in grouped) {
            val filesUri = runCatching { Uri.parse(collectionUri) }.getOrNull()
            if (filesUri == null) {
                onUnresolvedIds(group.map { it.id })
                continue
            }
            val volumeName = volumeNameFromMediaCollection(collectionUri)
            val byNumeric = groupByNumericId(group, onUnresolvedIds)
            for (chunk in byNumeric.keys.chunked(IdChunkSize)) {
                coroutineContext.ensureActive()
                val chunkTracks = chunk.flatMap { byNumeric[it].orEmpty() }
                try {
                    val args = chunk.toTypedArray()
                    val cursor = contentResolver.queryForLibraryScan(
                        filesUri,
                        fallbackFilesProjection(),
                        "${MediaStore.Files.FileColumns._ID} IN (${args.joinToString(",") { "?" }})",
                        args,
                        null,
                    )
                    if (cursor == null) {
                        onUnresolvedIds(chunkTracks.map { it.id })
                        continue
                    }
                    val found = HashSet<String>()
                    cursor.use { listing ->
                        val idIndex = listing.getColumnIndexOrThrow(MediaStore.Files.FileColumns._ID)
                        val nameIndex = listing.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DISPLAY_NAME)
                        val mimeIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.MIME_TYPE)
                        val sizeIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.SIZE)
                        val modifiedIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.DATE_MODIFIED)
                        val pathIndex = listing.getColumnIndex(MediaStore.Files.FileColumns.RELATIVE_PATH)
                        while (listing.moveToNext()) {
                            coroutineContext.ensureActive()
                            val mediaId = listing.getLong(idIndex)
                            val numeric = mediaId.toString()
                            found += numeric
                            val name = listing.getStringOrNull(nameIndex) ?: continue
                            val row = MediaStoreAudioRow(
                                mediaId = mediaId,
                                fileName = name,
                                contentUri = Uri.withAppendedPath(filesUri, numeric).toString(),
                                title = name.substringBeforeLast('.', name),
                                artist = canonicalUnknownArtist(),
                                album = null,
                                albumArtist = null,
                                albumId = null,
                                durationMs = 0L,
                                trackNumber = null,
                                discNumber = null,
                                year = null,
                                mimeType = LocalAudioFileTypes.resolvedMimeType(
                                    name,
                                    if (mimeIndex >= 0) listing.getStringOrNull(mimeIndex) else null,
                                ),
                                sizeBytes = if (sizeIndex >= 0) listing.getLongOrNull(sizeIndex) ?: 0L else 0L,
                                sampleRateHz = null,
                                dateModifiedSeconds = if (modifiedIndex >= 0) {
                                    listing.getLongOrNull(modifiedIndex) ?: 0L
                                } else {
                                    0L
                                },
                                relativePath = if (pathIndex >= 0) {
                                    LibraryScanPolicy.mediaStoreRelativePathForVolume(
                                        volumeName = volumeName,
                                        mediaStoreRelativePath = listing.getStringOrNull(pathIndex),
                                    )
                                } else {
                                    null
                                },
                                idPrefix = LibraryScanPolicy.MediaStoreFileIdPrefix,
                            )
                            if (LibraryScanPolicy.localFileIdentity(row.relativePath, name) == null) {
                                onUnresolvedIds(byNumeric[numeric].orEmpty().map { it.id })
                                continue
                            }
                            identities.add(
                                relativePath = row.relativePath,
                                sizeBytes = row.sizeBytes,
                                dateModifiedSeconds = row.dateModifiedSeconds,
                                displayName = name,
                                value = row.toTrackEntity(
                                    fingerprintsForBase(fingerprints, byNumeric[numeric].orEmpty(), row.libraryId()),
                                    readSampleRate = false,
                                    readMetadata = readMetadata,
                                ),
                            )
                        }
                    }
                    val missing = chunkTracks
                        .filter { LibraryScanPolicy.mediaStoreNumericId(it.id) !in found }
                        .map { it.id }
                    if (missing.isNotEmpty()) onUnresolvedIds(missing)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: RuntimeException) {
                    onUnresolvedIds(chunkTracks.map { it.id })
                    Log.w(TAG, "Cannot resolve MediaStore file identities; retaining SAF files.", error)
                }
            }
        }
    }

    private fun groupByNumericId(
        tracks: List<TrackFingerprint>,
        onUnresolvedIds: (List<String>) -> Unit,
    ): Map<String, List<TrackFingerprint>> {
        val byNumeric = LinkedHashMap<String, MutableList<TrackFingerprint>>()
        val unresolved = ArrayList<String>()
        for (track in tracks) {
            val numeric = LibraryScanPolicy.mediaStoreNumericId(track.id)
            if (numeric == null) unresolved += track.id
            else byNumeric.getOrPut(numeric) { mutableListOf() }.add(track)
        }
        if (unresolved.isNotEmpty()) onUnresolvedIds(unresolved)
        return byNumeric
    }

    private fun fingerprintsForBase(
        fingerprints: Map<String, TrackFingerprint>,
        sameFile: List<TrackFingerprint>,
        baseId: String,
    ): Map<String, TrackFingerprint> {
        if (fingerprints[baseId] != null) return fingerprints
        val donor = sameFile.firstOrNull() ?: return fingerprints
        return fingerprints + (baseId to donor.copy(
            id = baseId,
            contentUri = CueSheetPolicy.playbackUri(donor.contentUri),
        ))
    }

    private fun volumeNameFromMediaCollection(collectionUri: String): String? =
        runCatching { Uri.parse(collectionUri).pathSegments.firstOrNull()?.takeIf { it.isNotBlank() } }.getOrNull()

    private fun Cursor.toAudioRow(
        collection: MediaStoreCollection,
        columns: MediaStoreColumns,
    ): MediaStoreAudioRow {
        val mediaId = getLong(columns.idIndex)
        val rawTrack = getLongOrNull(columns.trackIndex)?.toInt()
        val albumId = getLongOrNull(columns.albumIdIndex)?.takeIf { it > 0L }
        val fileName = columns.fileNameIndex?.let { getStringOrNull(it) }
        return MediaStoreAudioRow(
            mediaId = mediaId,
            contentUri = Uri.withAppendedPath(collection.uri, mediaId.toString()).toString(),
            fileName = fileName,
            title = localAudioTitle(getStringOrNull(columns.titleIndex), fileName),
            artist = getStringOrNull(columns.artistIndex).takeUnlessUnknownMetadata() ?: canonicalUnknownArtist(),
            album = getStringOrNull(columns.albumIndex).takeUnlessUnknownMetadata(),
            albumArtist = columns.albumArtistIndex
                ?.let { getStringOrNull(it) }
                .takeUnlessUnknownMetadata(),
            albumId = albumId,
            durationMs = getLongOrNull(columns.durationIndex) ?: 0L,
            trackNumber = rawTrack?.rem(1000)?.takeIf { it > 0 },
            discNumber = rawTrack?.div(1000)?.takeIf { it > 0 },
            year = getLongOrNull(columns.yearIndex)?.toInt()?.takeIf { it > 0 },
            mimeType = getStringOrNull(columns.mimeIndex),
            sizeBytes = getLongOrNull(columns.sizeIndex) ?: 0L,
            sampleRateHz = columns.sampleRateIndex?.let { index ->
                getIntOrNull(index)?.takeIf { it > 0 }
            },
            dateModifiedSeconds = getLongOrNull(columns.modifiedIndex) ?: 0L,
            relativePath = relativePath(collection.volumeName, columns),
            genre = columns.genreIndex?.let { getStringOrNull(it) }?.takeIf { it.isNotBlank() },
            composer = columns.composerIndex?.let { getStringOrNull(it) }?.takeIf { it.isNotBlank() },
        )
    }

    private fun MediaStoreAudioRow.toTrackEntity(
        existingTracks: Map<String, TrackFingerprint>,
        readSampleRate: Boolean,
        readMetadata: Boolean = true,
    ): LibraryTrackEntity {
        val trackId = libraryId()
        val existingTrack = existingTracks[trackId]
        val entity = LibraryTrackEntity(
            id = trackId,
            contentUri = contentUri,
            title = title,
            fileName = fileName,
            artist = artist,
            album = album,
            albumArtist = albumArtist,
            artworkUri = (if (readMetadata) folderArtwork.primaryDirectory(relativePath, fileName) else null)
                ?: albumId?.let { "content://media/external/audio/albumart/$it" },
            durationMs = durationMs,
            trackNumber = trackNumber,
            discNumber = discNumber,
            year = year,
            mimeType = mimeType,
            genre = genre,
            composer = composer,
            sizeBytes = sizeBytes,
            sampleRateHz = LibraryScanPolicy.preferredSampleRateHz(sampleRateHz, existingTrack?.sampleRateHz),
            dateModifiedSeconds = dateModifiedSeconds,
            relativePath = relativePath,
        ).withFingerprint()
        if (!readMetadata) return entity
        try {
            if (LocalAudioContainerMetadata.supports(mimeType, fileName)) {
                val container = readScanMetadata(openMetadataInput(contentUri), LocalAudioContainerMetadata::read)
                    ?: throw IOException("Cannot read audio container metadata")
                val inspection = if (LocalAudioTagReadPolicy.prefersFileTags(mimeType, fileName)) {
                    readScanMetadata(openMetadataInput(contentUri), ::inspectLocalAudioTags)
                } else null
                val tags = mergeAudioTags(container.tags, inspection?.tags)
                val updated = entity.copy(
                    mimeType = container.mimeType ?: mimeType,
                    durationMs = container.durationMs.takeIf { it > 0 } ?: durationMs,
                    sampleRateHz = container.sampleRateHz.takeIf { readSampleRate } ?: entity.sampleRateHz,
                ).withAudioTags(tags).copy(
                    embeddedRating = tags?.rating ?: 0,
                    artworkUri = persistLocalArtwork(tags?.artworkBytes) ?: entity.artworkUri,
                ).withFingerprint().withFastPathSampleRate(existingTrack, readSampleRate, ::readSampleRateHz)
                return if (inspection?.tailReadFailed == true) updated.copy(
                    fingerprint = LibraryScanPolicy.PendingDocumentMetadataFingerprint,
                ) else updated
            }
            if (EchoDsdMetadata.isDsd(mimeType, fileName) || EchoDsdMetadata.isDsd(mimeType, contentUri)) {
                val dsd = readScanMetadata(openMetadataInput(contentUri), EchoDsdMetadata::read)
                    ?: throw IOException("Cannot read DSD metadata")
                return entity.copy(
                    durationMs = dsd.durationMs.takeIf { it > 0L } ?: durationMs,
                    sampleRateHz = dsd.sampleRateHz.takeIf { it > 0 } ?: sampleRateHz,
                ).withAudioTags(dsd.tags).copy(
                    embeddedRating = dsd.tags?.rating ?: 0,
                    artworkUri = persistLocalArtwork(dsd.tags?.artworkBytes) ?: entity.artworkUri,
                ).withFingerprint()
            }
            val tagged = if (LocalAudioTagReadPolicy.prefersFileTags(mimeType, fileName ?: contentUri)) {
                val inspection = readScanMetadata(openMetadataInput(contentUri), ::inspectLocalAudioTags)
                val tags = inspection.tags
                val ape = inspection.ape
                val updated = entity.withAudioTags(tags).copy(
                    mimeType = ape?.let { EchoApeMetadata.MimeType } ?: entity.mimeType,
                    durationMs = ape?.durationMs ?: entity.durationMs,
                    sampleRateHz = ape?.sampleRateHz?.takeIf { readSampleRate } ?: entity.sampleRateHz,
                    embeddedRating = tags?.rating ?: 0,
                    artworkUri = persistLocalArtwork(tags?.artworkBytes) ?: entity.artworkUri,
                ).withFingerprint()
                if (inspection.tailReadFailed) return updated.copy(fingerprint = LibraryScanPolicy.PendingDocumentMetadataFingerprint)
                updated
            } else {
                entity.copy(embeddedRating = 0)
            }
            return tagged.withFastPathSampleRate(existingTrack, readSampleRate, ::readSampleRateHz)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w(TAG, "Cannot read MediaStore metadata; retaining existing tags for retry.", error)
            return entity.copy(fingerprint = LibraryScanPolicy.PendingDocumentMetadataFingerprint)
        }
    }

    private fun expandCueTracks(
        track: LibraryTrackEntity,
        fileName: String?,
        cueSheets: Map<String, CueSheet>,
        externalReadFailed: Boolean,
    ): CueExpansion {
        val sheet = fileName?.let { cueSheets[cueFolderKey(track.relativePath.orEmpty().trim('/'), it)] }
        return track.expandLocalCue(contentResolver, sheet, fileName, externalReadFailed)
    }

    private fun hasCueSheet(relativePath: String?, fileName: String?, cueSheets: Map<String, CueSheet>): Boolean =
        fileName != null && cueFolderKey(relativePath.orEmpty().replace('\\', '/').trim('/'), fileName) in cueSheets


    private fun openMetadataInput(contentUri: String) =
        contentResolver.openLocalTagInput(Uri.parse(contentUri)) ?: throw IOException("Cannot open audio metadata")

    internal fun readAudioTagsFromUri(contentUri: String, mimeType: String? = null): AudioTagFields? =
        runCatching {
            contentResolver.openLocalTagInput(Uri.parse(contentUri))?.use { input ->
                if (EchoDsdMetadata.isDsd(mimeType, contentUri)) {
                    EchoDsdMetadata.read(input)?.tags
                } else {
                    readLocalAudioTags(input)
                }
            }
        }.onFailure { error ->
            if (error is CancellationException) throw error
            Log.d(TAG, "Unable to read audio tags for $contentUri.", error)
        }.getOrNull()

    internal fun isLocalFileTagBackfillComplete(): Boolean = localFileTagBackfillMarker().exists()

    internal fun readExtendedScanMetadata(track: LibraryTrackEntity): LocalAudioContainerInfo? {
        val info = try {
            contentResolver.openInputStream(Uri.parse(track.contentUri))?.use(LocalAudioContainerMetadata::read)
        } catch (error: CancellationException) { throw error } catch (_: Exception) { null }
        val tags = mergeAudioTags(info?.tags, if (LocalAudioTagReadPolicy.prefersFileTags(track.mimeType, track.fileName)) {
            readAudioTagsFromUri(track.contentUri, track.mimeType)
        } else null)
        if (info == null && tags == null) return null
        return (info ?: LocalAudioContainerInfo(0L, null)).copy(tags = tags)
    }

    internal fun markLocalFileTagBackfillComplete() {
        runCatching { localFileTagBackfillMarker().writeText("1") }
    }

    internal fun isAggregationKeyBackfillComplete(): Boolean = aggregationKeyBackfillMarker().exists()

    internal fun markAggregationKeyBackfillComplete() {
        runCatching { aggregationKeyBackfillMarker().writeText("1") }
    }

    private fun localFileTagBackfillMarker(): java.io.File =
        java.io.File(appContext.filesDir, "local-file-tag-backfill-v6")

    private fun aggregationKeyBackfillMarker(): java.io.File =
        java.io.File(appContext.filesDir, "library-aggregation-keys-v7")

    internal fun readSampleRateHz(contentUri: String): Int? =
        runCatching {
            val uri = Uri.parse(contentUri)
            readLocalAudioSampleRate(contentResolver, uri)
        }.onFailure { error ->
            if (error is CancellationException) throw error
            Log.d(TAG, "Unable to read audio sample rate for $contentUri.", error)
        }.getOrNull()

    private fun Cursor.relativePath(
        collectionVolumeName: String?,
        columns: MediaStoreColumns,
    ): String? {
        val rowVolumeName = columns.volumeNameIndex?.let { index ->
            getStringOrNull(index)
        }
        val volumeName = LibraryScanPolicy.resolvedMediaStoreVolumeName(
            collectionVolumeName = collectionVolumeName,
            rowVolumeName = rowVolumeName,
        )
        return when {
            columns.relativePathIndex != null -> LibraryScanPolicy.mediaStoreRelativePathForVolume(
                volumeName = volumeName,
                mediaStoreRelativePath = getStringOrNull(columns.relativePathIndex),
            )
            columns.dataIndex != null -> {
                @Suppress("DEPRECATION")
                val storageRoot = Environment.getExternalStorageDirectory()
                    .absolutePath
                    .replace('\\', '/')
                    .trimEnd('/')
                LibraryScanPolicy.legacyDataRelativePath(
                    dataPath = getStringOrNull(columns.dataIndex),
                    primaryStorageRoot = storageRoot,
                )
            }
            else -> LibraryScanPolicy.mediaStoreRelativePathForVolume(volumeName, null)
        }
    }

    private fun audioCollections(relativePathPrefix: String?): List<MediaStoreCollection> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return listOf(
                MediaStoreCollection(
                    uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                    volumeName = null,
                ),
            )
        }
        val volumeNames = runCatching { MediaStore.getExternalVolumeNames(appContext) }
            .getOrDefault(emptySet())
        val selectedNames = if (
            LibraryScanPolicy.shouldScanAllMediaStoreVolumes(Build.VERSION.SDK_INT, relativePathPrefix)
        ) {
            volumeNames.ifEmpty { listOf(MediaStore.VOLUME_EXTERNAL) }
        } else {
            volumeNames.filter(LibraryScanPolicy::isPrimaryMediaStoreVolume)
                .ifEmpty { listOf(MediaStore.VOLUME_EXTERNAL_PRIMARY) }
        }
        return selectedNames.map { volumeName ->
            MediaStoreCollection(
                uri = MediaStore.Audio.Media.getContentUri(volumeName),
                volumeName = volumeName,
            )
        }
    }

    private data class MediaStoreColumns(
        val idIndex: Int,
        val titleIndex: Int,
        val fileNameIndex: Int?,
        val artistIndex: Int,
        val albumIndex: Int,
        val albumArtistIndex: Int?,
        val albumIdIndex: Int,
        val durationIndex: Int,
        val trackIndex: Int,
        val yearIndex: Int,
        val mimeIndex: Int,
        val sizeIndex: Int,
        val modifiedIndex: Int,
        val relativePathIndex: Int?,
        val dataIndex: Int?,
        val sampleRateIndex: Int?,
        val volumeNameIndex: Int?,
        val genreIndex: Int?,
        val composerIndex: Int?,
    ) {
        companion object {
            fun from(cursor: Cursor): MediaStoreColumns =
                MediaStoreColumns(
                    idIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID),
                    titleIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE),
                    fileNameIndex = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME).takeIf { it >= 0 },
                    artistIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST),
                    albumIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM),
                    // API 30 之前不在投影里;个别 OEM provider 也可能不返回,统一容错
                    albumArtistIndex = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ARTIST)
                        .takeIf { it >= 0 },
                    albumIdIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID),
                    durationIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION),
                    trackIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK),
                    yearIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.YEAR),
                    mimeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE),
                    sizeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE),
                    modifiedIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED),
                    relativePathIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        cursor.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH).takeIf { it >= 0 }
                    } else {
                        null
                    },
                    dataIndex = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        @Suppress("DEPRECATION")
                        cursor.getColumnIndex(MediaStore.Audio.Media.DATA).takeIf { it >= 0 }
                    } else {
                        null
                    },
                    sampleRateIndex = if (
                        LibraryScanPolicy.mediaStoreSampleRateColumnAvailable(Build.VERSION.SDK_INT)
                    ) {
                        cursor.getColumnIndex(SampleRateColumn).takeIf { it >= 0 }
                    } else {
                        null
                    },
                    volumeNameIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        cursor.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME).takeIf { it >= 0 }
                    } else {
                        null
                    },
                    genreIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        cursor.getColumnIndex(MediaStore.Audio.Media.GENRE).takeIf { it >= 0 }
                    } else {
                        null
                    },
                    composerIndex = cursor.getColumnIndex(MediaStore.Audio.Media.COMPOSER).takeIf { it >= 0 },
                )
        }
    }

    private fun audioSelection(relativePathPrefix: String?): Pair<String, Array<String>?> {
        val (nameSql, nameArgs) = LocalAudioFileTypes.mediaStoreFallbackNameClause(
            MediaStore.Audio.Media.DISPLAY_NAME,
        )
        val inclusion = LocalAudioFileTypes.mediaStoreAudioInclusionSql(
            isMusic = MediaStore.Audio.Media.IS_MUSIC,
            isPodcast = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                MediaStore.Audio.Media.IS_PODCAST
            } else {
                null
            },
            isRingtone = MediaStore.Audio.Media.IS_RINGTONE,
            isAlarm = MediaStore.Audio.Media.IS_ALARM,
            isNotification = MediaStore.Audio.Media.IS_NOTIFICATION,
        )
        val musicSelection = "($inclusion OR $nameSql)"
        if (relativePathPrefix == null) return musicSelection to nameArgs

        val escapedPrefix = "${escapeSqlLikeArgument(relativePathPrefix)}%"
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "$musicSelection AND ${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ? ESCAPE '\\'" to
                (nameArgs + escapedPrefix)
        } else {
            @Suppress("DEPRECATION")
            val root = Environment.getExternalStorageDirectory()
                .absolutePath
                .replace('\\', '/')
                .trimEnd('/')
            @Suppress("DEPRECATION")
            "$musicSelection AND ${MediaStore.Audio.Media.DATA} LIKE ? ESCAPE '\\'" to
                (nameArgs + "${escapeSqlLikeArgument("$root/$relativePathPrefix")}%")
        }
    }

    // 注意:异常必须上抛(与全量查询一致),吞掉会让该卷被当成空卷而触发误删
    private suspend fun queryChangeProbe(
        collection: MediaStoreCollection,
        selection: String,
        selectionArgs: Array<String>?,
    ): Cursor? {
        val projection = if (includeChangeProbePathColumns) {
            changeProbeProjection()
        } else {
            ChangeProbeProjection
        }
        return try {
            contentResolver.queryForLibraryScan(
                collection.uri,
                projection,
                selection,
                selectionArgs,
                null,
            )
        } catch (error: IllegalArgumentException) {
            if (!includeChangeProbePathColumns) throw error
            Log.w(TAG, "MediaStore change probe path columns unavailable; retrying without them.", error)
            includeChangeProbePathColumns = false
            contentResolver.queryForLibraryScan(
                collection.uri,
                ChangeProbeProjection,
                selection,
                selectionArgs,
                null,
            )
        }
    }

    private fun changeProbeProjection(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ChangeProbeProjection +
                MediaStore.Audio.Media.RELATIVE_PATH +
                MediaStore.MediaColumns.VOLUME_NAME
        } else {
            @Suppress("DEPRECATION")
            ChangeProbeProjection + MediaStore.Audio.Media.DATA
        }

    private fun Cursor.probeRelativePath(
        collectionVolumeName: String?,
        relativePathIndex: Int,
        volumeNameIndex: Int,
        dataIndex: Int,
    ): String? {
        if (relativePathIndex < 0 && dataIndex < 0) return null
        val rowVolumeName = if (volumeNameIndex >= 0) getStringOrNull(volumeNameIndex) else null
        val volumeName = LibraryScanPolicy.resolvedMediaStoreVolumeName(
            collectionVolumeName = collectionVolumeName,
            rowVolumeName = rowVolumeName,
        )
        return when {
            relativePathIndex >= 0 -> LibraryScanPolicy.mediaStoreRelativePathForVolume(
                volumeName = volumeName,
                mediaStoreRelativePath = getStringOrNull(relativePathIndex),
            )
            else -> {
                @Suppress("DEPRECATION")
                val storageRoot = Environment.getExternalStorageDirectory()
                    .absolutePath
                    .replace('\\', '/')
                    .trimEnd('/')
                LibraryScanPolicy.legacyDataRelativePath(
                    dataPath = getStringOrNull(dataIndex),
                    primaryStorageRoot = storageRoot,
                )
            }
        }
    }

    private suspend fun queryAudioListing(
        collection: MediaStoreCollection,
        selection: String,
        selectionArgs: Array<String>?,
    ): Cursor? {
        return try {
            contentResolver.queryForLibraryScan(
                collection.uri,
                projection(),
                selection,
                selectionArgs,
                null,
            )
        } catch (error: IllegalArgumentException) {
            if (
                !includeSampleRateColumn ||
                !LibraryScanPolicy.isUnsupportedMediaStoreSampleRateColumn(error)
            ) {
                throw error
            }
            Log.w(TAG, "MediaStore sample_rate column is unavailable; retrying without it.", error)
            includeSampleRateColumn = false
            contentResolver.queryForLibraryScan(
                collection.uri,
                projection(),
                selection,
                selectionArgs,
                null,
            )
        }
    }

    private fun projection(): Array<String> {
        var columns = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            QProjection
        } else {
            LegacyProjection
        }
        if (LibraryScanPolicy.mediaStoreAlbumArtistColumnAvailable(Build.VERSION.SDK_INT)) {
            columns += MediaStore.Audio.Media.ALBUM_ARTIST
        }
        if (includeSampleRateColumn) {
            columns += SampleRateColumn
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            columns += MediaStore.Audio.Media.GENRE
        }
        columns += MediaStore.Audio.Media.COMPOSER
        return columns
    }

    private companion object {
        const val DefaultBatchSize = 500

        // SQLite 绑定变量上限 999,留余量
        const val IdChunkSize = 500
        const val TAG = "MediaStoreTrackScanner"

        val ChangeProbeProjection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DISPLAY_NAME,
        )

        val BaseProjection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.YEAR,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_MODIFIED,
        )

        val QProjection = BaseProjection +
            MediaStore.Audio.Media.RELATIVE_PATH +
            MediaStore.MediaColumns.VOLUME_NAME

        const val SampleRateColumn = "sample_rate"

        @Suppress("DEPRECATION")
        val LegacyProjection = BaseProjection + MediaStore.Audio.Media.DATA

    }
}

private data class MediaStoreCollection(
    val uri: Uri,
    val volumeName: String?,
)

private fun MediaStoreAudioRow.libraryId(): String = "$idPrefix$mediaId"

private fun fallbackFilesProjection(): Array<String> {
    val columns = arrayOf(
        MediaStore.Files.FileColumns._ID,
        MediaStore.Files.FileColumns.DISPLAY_NAME,
        MediaStore.Files.FileColumns.MIME_TYPE,
        MediaStore.Files.FileColumns.SIZE,
        MediaStore.Files.FileColumns.DATE_MODIFIED,
    )
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        columns + MediaStore.Files.FileColumns.RELATIVE_PATH
    } else {
        columns
    }
}

private fun fallbackFilesUri(volumeName: String?): Uri? =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        MediaStore.Files.getContentUri(volumeName ?: MediaStore.VOLUME_EXTERNAL)
    } else {
        MediaStore.Files.getContentUri("external")
    }

private fun fallbackFilesSelection(relativePathPrefix: String?): Pair<String, Array<String>> {
    val (nameSql, nameArgs) = LocalAudioFileTypes.mediaStoreFallbackNameClause(
        MediaStore.Files.FileColumns.DISPLAY_NAME,
    )
    val base =
        "$nameSql AND ${MediaStore.Files.FileColumns.MEDIA_TYPE} != ${MediaStore.Files.FileColumns.MEDIA_TYPE_AUDIO}" +
            " AND (${MediaStore.Files.FileColumns.MIME_TYPE} IS NULL OR ${MediaStore.Files.FileColumns.MIME_TYPE} NOT LIKE 'video/%')"
    val normalized = normalizeRelativePathPrefix(relativePathPrefix) ?: return base to nameArgs
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStorageDirectory()
            .absolutePath
            .replace('\\', '/')
            .trimEnd('/')
        @Suppress("DEPRECATION")
        return "$base AND ${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\'" to
            (nameArgs + "${escapeSqlLikeArgument("$root/$normalized")}%")
    }
    return "$base AND ${MediaStore.Files.FileColumns.RELATIVE_PATH} LIKE ? ESCAPE '\\'" to
        (nameArgs + "${escapeSqlLikeArgument(normalized)}%")
}

private data class MediaStoreAudioRow(
    val mediaId: Long,
    val fileName: String?,
    val contentUri: String,
    val title: String,
    val artist: String,
    val album: String?,
    val albumArtist: String?,
    val albumId: Long?,
    val durationMs: Long,
    val trackNumber: Int?,
    val discNumber: Int?,
    val year: Int?,
    val mimeType: String?,
    val sizeBytes: Long,
    val sampleRateHz: Int?,
    val dateModifiedSeconds: Long,
    val relativePath: String?,
    val genre: String? = null,
    val composer: String? = null,
    val idPrefix: String = LibraryScanPolicy.MediaStoreNativeIdPrefix,
)

internal fun LibraryTrackEntity.withFastPathSampleRate(
    existingTrack: TrackFingerprint?,
    readSampleRate: Boolean = true,
    sampleRateReader: (String) -> Int?,
): LibraryTrackEntity {
    if (!LibraryScanPolicy.shouldReadSampleRateFromFile(readSampleRate, sampleRateHz)) {
        return this
    }
    val fingerprintMatches = existingTrack != null && existingTrack.fingerprint == fingerprint
    val readRate = sampleRateReader(contentUri) ?: sampleRateHz
    if (readRate == sampleRateHz && fingerprintMatches) return this
    return copy(sampleRateHz = readRate).withFingerprint()
}
