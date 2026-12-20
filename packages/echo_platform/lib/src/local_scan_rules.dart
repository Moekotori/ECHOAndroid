import 'package:flutter/services.dart';

typedef ScanMap = Map<Object?, Object?>;

final class FolderScanRules {
  const FolderScanRules({
    this.watch = true,
    this.importITunes = true,
    this.importOtherPlaylists = true,
    this.ignoredPaths = '',
  });
  factory FolderScanRules.fromMap(ScanMap value) => FolderScanRules(
    watch: value['watch'] == true,
    importITunes: value['importITunes'] == true,
    importOtherPlaylists: value['importOtherPlaylists'] == true,
    ignoredPaths: value['ignoredPaths'] as String? ?? '',
  );
  final bool watch, importITunes, importOtherPlaylists;
  final String ignoredPaths;
  Map<String, Object> toMap() => {
    'watch': watch,
    'importITunes': importITunes,
    'importOtherPlaylists': importOtherPlaylists,
    'ignoredPaths': ignoredPaths,
  };
}

final class ScanRules {
  const ScanRules({
    this.minDurationMs = 0,
    this.minSizeBytes = 0,
    this.excludeHiddenFolders = true,
    this.excludeNonMusicFolders = true,
    this.allowedExtensions = const [],
    this.blockedExtensions = const [],
    this.excludedNameKeywords = const [],
    this.excludedRelativePaths = const [],
  });
  factory ScanRules.fromMap(ScanMap v) => ScanRules(
    minDurationMs: v['minDurationMs'] as int,
    minSizeBytes: v['minSizeBytes'] as int,
    excludeHiddenFolders: v['excludeHiddenFolders'] as bool,
    excludeNonMusicFolders: v['excludeNonMusicFolders'] as bool,
    allowedExtensions: (v['allowedExtensions'] as List).cast<String>(),
    blockedExtensions: (v['blockedExtensions'] as List).cast<String>(),
    excludedNameKeywords: (v['excludedNameKeywords'] as List).cast<String>(),
    excludedRelativePaths: (v['excludedRelativePaths'] as List).cast<String>(),
  );
  final int minDurationMs, minSizeBytes;
  final bool excludeHiddenFolders, excludeNonMusicFolders;
  final List<String> allowedExtensions,
      blockedExtensions,
      excludedNameKeywords,
      excludedRelativePaths;
  Map<String, Object> toMap() => {
    'minDurationMs': minDurationMs,
    'minSizeBytes': minSizeBytes,
    'excludeHiddenFolders': excludeHiddenFolders,
    'excludeNonMusicFolders': excludeNonMusicFolders,
    'allowedExtensions': allowedExtensions,
    'blockedExtensions': blockedExtensions,
    'excludedNameKeywords': excludedNameKeywords,
    'excludedRelativePaths': excludedRelativePaths,
  };
}

final class FolderSelection {
  FolderSelection(ScanMap v)
    : token = v['token'] as String,
      id = v['id'] as String,
      location = (v['location'] ?? v['id']) as String,
      rules = FolderScanRules.fromMap(v['rules'] as ScanMap);
  final String token, id, location;
  final FolderScanRules rules;
}

final class DiscoveredPlaylist {
  DiscoveredPlaylist(ScanMap v)
    : id = v['id'] as String,
      name = v['name'] as String,
      imported = v['alreadyImported'] as bool,
      matched = v['matched'] as int,
      total = v['total'] as int,
      error = v['error'] as bool;
  final String id, name;
  final int matched, total;
  final bool imported, error;
}

final class PlaylistDiscovery {
  PlaylistDiscovery(ScanMap v)
    : partial = v['partial'] as bool,
      hasMore = v['hasMore'] == true,
      items = [
        for (final item in v['items'] as List)
          DiscoveredPlaylist(item as ScanMap),
      ];
  final bool partial, hasMore;
  final List<DiscoveredPlaylist> items;
}

class LocalImportSettings {
  const LocalImportSettings();
  static const _channel = MethodChannel('app.echo.platform/library');
  Future<ScanRules> read() async =>
      ScanRules.fromMap((await _channel.invokeMapMethod('readScanRules'))!);
  Future<void> save(ScanRules rules) =>
      _channel.invokeMethod('saveScanRules', {'rules': rules.toMap()});
  Future<void> migrateDuration(int ms) =>
      _channel.invokeMethod('migrateScanDuration', {'ms': ms});
  Future<String?> chooseExcludedPath() =>
      _channel.invokeMethod('chooseExcludedPath');
  Future<FolderSelection?> select(String? expected) async {
    final v = await _channel.invokeMapMethod('selectFolder', {
      'expected': expected,
    });
    return v == null ? null : FolderSelection(v);
  }

  Future<void> confirm(String token, FolderScanRules rules) async {
    await _channel.invokeMapMethod('confirmFolder', {
      'token': token,
      'rules': rules.toMap(),
    });
  }

  Future<void> update(String id, FolderScanRules rules) => _channel
      .invokeMethod('updateFolderRules', {'id': id, 'rules': rules.toMap()});
  Future<PlaylistDiscovery?> discover({bool choose = false}) async {
    final v = await _channel.invokeMapMethod(
      choose ? 'discoverInFolder' : 'discoverPlaylists',
    );
    return v == null ? null : PlaylistDiscovery(v);
  }

  Future<void> importPlaylist(String id) =>
      _channel.invokeMethod('importDiscovered', {'id': id});
}
