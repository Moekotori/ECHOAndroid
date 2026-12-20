import 'package:flutter/foundation.dart';
import 'local_scan_rules.dart';

final class LocalLyricHit {
  LocalLyricHit.fromMap(Map<Object?, Object?> row)
    : track = LocalMusicTrack.fromMap(row['track'] as Map<Object?, Object?>),
      line = row['line'] as String,
      position = switch (row['positionMs']) {
        final int ms => Duration(milliseconds: ms),
        _ => null,
      };

  final LocalMusicTrack track;
  final String line;
  final Duration? position;
}

enum LocalScanPhase {
  idle,
  preparing,
  queryingMediaStore,
  diffing,
  writingDatabase,
  cleaningRemoved,
  completed,
  cancelled,
  error,
}

@immutable
final class LocalScanSnapshot {
  const LocalScanSnapshot({
    required this.phase,
    this.id,
    this.folderId,
    this.scannedCount = 0,
    this.scannedFiles,
    this.stage,
    this.folderCount = 0,
    this.folderIndex,
    this.folderErrors = const {},
    this.totalCount,
    this.insertedCount = 0,
    this.updatedCount = 0,
    this.deletedCount = 0,
    this.skippedCount = 0,
    this.unmatchedCueCount = 0,
    this.currentTitle,
    this.errorCode,
    this.automatic = false,
    this.importedPlaylists = 0,
    this.partialPlaylists = false,
    this.skipReasons = const {},
    this.skippedSamples = const [],
  });

  factory LocalScanSnapshot.fromMap(Map<Object?, Object?> value) =>
      LocalScanSnapshot(
        phase: LocalScanPhase.values.byName(value['phase'] as String),
        id: value['id'] as String?,
        folderId: value['folderId'] as String?,
        scannedCount: value['scannedCount'] as int,
        scannedFiles: value['scannedFiles'] as int?,
        stage: value['stage'] as String?,
        folderCount: value['folderCount'] as int? ?? 0,
        folderIndex: value['folderIndex'] as int?,
        folderErrors: (value['folderErrors'] as Map? ?? {})
            .cast<String, String>(),
        totalCount: value['totalCount'] as int?,
        insertedCount: value['insertedCount'] as int,
        updatedCount: value['updatedCount'] as int,
        deletedCount: value['deletedCount'] as int,
        skippedCount: value['skippedCount'] as int,
        unmatchedCueCount: value['unmatchedCueCount'] as int,
        currentTitle: value['currentTitle'] as String?,
        errorCode: value['error'] as String?,
        automatic: value['automatic'] == true,
        importedPlaylists: value['importedPlaylists'] as int? ?? 0,
        partialPlaylists: value['partialPlaylists'] == true,
        skipReasons: (value['skipReasons'] as Map? ?? {}).cast<String, int>(),
        skippedSamples: [
          for (final item in value['skippedSamples'] as List? ?? [])
            (
              reason: item['reason'] as String,
              name: item['name'] as String,
              path: item['path'] as String?,
            ),
        ],
      );

  final LocalScanPhase phase;
  final String? id;
  final String? folderId;
  final int scannedCount;
  final int? scannedFiles;

  /// Native progress counts rejected items as visited. They are not tracks.
  int get scannedTracks => (scannedCount - skippedCount).clamp(0, scannedCount);
  final String? stage;
  final int folderCount;
  final int? folderIndex;
  final Map<String, String> folderErrors;
  final int? totalCount;
  final int insertedCount;
  final int updatedCount;
  final int deletedCount;
  final int skippedCount;
  final int unmatchedCueCount;
  final String? currentTitle;
  final String? errorCode;
  final bool automatic, partialPlaylists;
  final int importedPlaylists;
  final Map<String, int> skipReasons;
  final List<({String reason, String name, String? path})> skippedSamples;

  bool get isFinished => switch (phase) {
    LocalScanPhase.completed ||
    LocalScanPhase.cancelled ||
    LocalScanPhase.error => true,
    _ => false,
  };

  bool get isScanning => phase != LocalScanPhase.idle && !isFinished;
}

@immutable
final class LocalMusicFolder {
  const LocalMusicFolder({
    required this.id,
    required this.name,
    required this.hasAccess,
    this.lastScanAt,
    this.lastAttemptFailed = false,
    this.location,
    this.storageAvailable = true,
    this.rules = const FolderScanRules(),
  });

  factory LocalMusicFolder.fromMap(Map<Object?, Object?> value) {
    final scannedAtMs = value['lastScanAtMs'] as int?;
    return LocalMusicFolder(
      id: value['id'] as String,
      name: value['name'] as String,
      hasAccess: value['hasAccess'] as bool,
      location: value['location'] as String?,
      storageAvailable: value['storageAvailable'] != false,
      lastScanAt: scannedAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(scannedAtMs),
      lastAttemptFailed: value['lastAttemptFailed'] as bool,
      rules: value['rules'] is ScanMap
          ? FolderScanRules.fromMap(value['rules'] as ScanMap)
          : const FolderScanRules(),
    );
  }

  final String id;
  final String name;
  final bool hasAccess;
  final DateTime? lastScanAt;
  final String? location;
  final bool storageAvailable;
  final bool lastAttemptFailed;
  final FolderScanRules rules;
}

@immutable
final class LocalMusicTrack {
  const LocalMusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.duration,
    this.album,
    this.albumArtist,
    this.albumId,
    this.genre,
    this.composer,
    this.mimeType,
    this.fileName,
    this.sizeBytes,
    this.folder,
    this.sampleRateHz,
    this.channelCount,
    this.pinyinTitle,
    this.mqa = false,
    this.favorite = false,
    this.rating = 0,
    this.hasArtwork = false,
    this.clipStart = Duration.zero,
    this.clipEnd = Duration.zero,
    this.trackNumber,
    this.discNumber,
    this.year,
  });

  factory LocalMusicTrack.fromMap(Map<Object?, Object?> value) =>
      LocalMusicTrack(
        id: value['id'] as String,
        title: value['title'] as String,
        artist: value['artist'] as String,
        duration: Duration(milliseconds: value['durationMs'] as int),
        album: value['album'] as String?,
        albumArtist: value['albumArtist'] as String?,
        albumId: value['albumId'] as String?,
        genre: value['genre'] as String?,
        composer: value['composer'] as String?,
        mimeType: value['mimeType'] as String?,
        fileName: value['fileName'] as String?,
        sizeBytes: _positive(value['sizeBytes']),
        folder: value['folder'] as String?,
        sampleRateHz: value['sampleRateHz'] as int?,
        channelCount: _positive(value['channelCount']),
        pinyinTitle: value['pinyinTitle'] as String?,
        mqa: value['mqa'] == true,
        favorite: value['favorite'] == true,
        rating: value['rating'] as int? ?? 0,
        hasArtwork: value['hasArtwork'] == true,
        clipStart: Duration(milliseconds: value['clipStartMs'] as int),
        clipEnd: Duration(milliseconds: value['clipEndMs'] as int),
        trackNumber: _positive(value['trackNumber']),
        discNumber: _positive(value['discNumber']),
        year: _positive(value['year']),
      );

  /// Stable catalog ID used by the native media layer to resolve playback.
  final String id;
  final String title;
  final String artist;
  final Duration duration;
  final String? album;
  final String? albumArtist, albumId, genre, composer;
  final String? mimeType;
  final String? fileName, folder;
  final int? sizeBytes;
  final int? sampleRateHz, channelCount;
  final String? pinyinTitle;
  final bool mqa, favorite, hasArtwork;
  final int rating;
  final Duration clipStart;
  final Duration clipEnd;

  /// Tag positions and release year. Null when the tag is missing or zero.
  final int? trackNumber, discNumber, year;
}

int? _positive(Object? value) => value is int && value > 0 ? value : null;

/// One local album from the catalog's album summaries.
@immutable
final class LocalMusicAlbum {
  const LocalMusicAlbum({
    required this.id,
    required this.title,
    required this.albumArtist,
    required this.trackCount,
    required this.duration,
    this.year,
    this.lead,
  });

  factory LocalMusicAlbum.fromMap(Map<Object?, Object?> value) =>
      LocalMusicAlbum(
        id: value['id'] as String,
        title: value['title'] as String,
        albumArtist: value['albumArtist'] as String,
        trackCount: value['trackCount'] as int,
        duration: Duration(milliseconds: value['durationMs'] as int),
        year: _positive(value['year']),
        lead: switch (value['lead']) {
          final Map<Object?, Object?> track => LocalMusicTrack.fromMap(track),
          _ => null,
        },
      );

  /// Stable catalog key; pass it to [LocalMusicLibrary.albumTracks].
  final String id;
  final String title, albumArtist;
  final int trackCount;
  final Duration duration;
  final int? year;

  /// A representative track, preferring one with artwork, for the cover and format.
  final LocalMusicTrack? lead;
}

@immutable
final class LocalAlbumPage {
  const LocalAlbumPage({
    required this.albums,
    required this.totalCount,
    this.nextOffset,
  });

  factory LocalAlbumPage.fromMap(Map<Object?, Object?> value) => LocalAlbumPage(
    albums: List.unmodifiable(
      (value['albums'] as List<Object?>).map(
        (album) => LocalMusicAlbum.fromMap(album as Map<Object?, Object?>),
      ),
    ),
    totalCount: value['totalCount'] as int,
    nextOffset: value['nextOffset'] as int?,
  );

  final List<LocalMusicAlbum> albums;
  final int totalCount;
  final int? nextOffset;
}

@immutable
final class LocalTrackPage {
  const LocalTrackPage({
    required this.tracks,
    required this.totalCount,
    this.nextOffset,
  });

  factory LocalTrackPage.fromMap(Map<Object?, Object?> value) => LocalTrackPage(
    tracks: List.unmodifiable(
      (value['tracks'] as List<Object?>).map(
        (track) => LocalMusicTrack.fromMap(track as Map<Object?, Object?>),
      ),
    ),
    totalCount: value['totalCount'] as int,
    nextOffset: value['nextOffset'] as int?,
  );

  final List<LocalMusicTrack> tracks;
  final int totalCount;
  final int? nextOffset;
}
