import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef CloudResource = ({String sourceId, String key});

enum CloudProvider {
  navidrome('Navidrome'),
  jellyfin('Jellyfin'),
  emby('Emby'),
  fnMusic('Fn Music'),
  smb('SMB'),
  sshfs('SSHFS'),
  webDav('WebDAV'),
  alist('AList / OpenList'),
  oneDrive('OneDrive'),
  googleDrive('Google Drive');

  const CloudProvider(this.label);
  final String label;

  bool get usesWebDav => this == webDav || this == alist;
  bool get mediaServer =>
      this == navidrome || this == jellyfin || this == emby || this == fnMusic;
  bool get mounted => this == smb || this == sshfs;
  bool get passwordForm => usesWebDav || mediaServer || this == smb;
}

class CloudSource {
  const CloudSource({
    required this.id,
    required this.provider,
    this.name = '',
    this.endpoint = '',
    this.username = '',
    this.bitRate = 0,
    this.scrobble = true,
    this.apiKey = false,
  });

  factory CloudSource.fromMap(Map<dynamic, dynamic> value) => CloudSource(
    id: value['id'] as String,
    provider: CloudProvider.values.byName(value['kind'] as String),
    name: value['name'] as String? ?? '',
    endpoint: value['endpoint'] as String? ?? '',
    username: value['user'] as String? ?? '',
    bitRate: value['bitRate'] as int? ?? 0,
    scrobble: value['scrobble'] != false,
    apiKey: value['apiKey'] == true,
  );

  final String id, name, endpoint, username;
  final CloudProvider provider;
  final int bitRate;
  final bool scrobble, apiKey;
}

class CloudSources {
  const CloudSources({required this.entries, required this.available});

  final List<CloudSource> entries;
  final Set<CloudProvider> available;
}

class CloudEntry {
  const CloudEntry({
    required this.key,
    required this.name,
    this.trackId,
    this.title = '',
    this.artist,
    this.album,
    this.mimeType,
    this.coverKey,
    this.duration = Duration.zero,
  });

  factory CloudEntry.fromMap(Map<dynamic, dynamic> value) => CloudEntry(
    key: value['key'] as String,
    name: value['name'] as String,
    trackId: value['id'] as String?,
    title: value['title'] as String,
    artist: value['artist'] as String?,
    album: value['album'] as String?,
    mimeType: value['mime'] as String?,
    coverKey: value['coverKey'] as String?,
    duration: Duration(milliseconds: value['durationMs'] as int? ?? 0),
  );

  final String key, name, title;
  final String? trackId, artist, album, mimeType, coverKey;
  final Duration duration;
  bool get isFolder => trackId == null;

  Map<String, Object?> get playbackArguments => {
    'key': key,
    'title': title.isEmpty ? name : title,
    'artist': artist,
    'album': album,
    'mime': mimeType,
    if (coverKey != null) 'coverKey': coverKey,
    'durationMs': duration.inMilliseconds,
  };
}

class CloudDirectoryPageData {
  const CloudDirectoryPageData(this.entries, {this.nextCursor});

  final List<CloudEntry> entries;
  final String? nextCursor;
}

class CloudIndexStatus {
  const CloudIndexStatus(
    this.running,
    this.scanned,
    this.count,
    this.indexed,
    this.error,
  );

  final bool running, indexed;
  final int scanned, count;
  final String? error;
}

class CloudIndexLibrary {
  const CloudIndexLibrary();

  static CloudIndexLibrary? get device =>
      CloudLibrary.device == null ? null : const CloudIndexLibrary();
  static const _methods = MethodChannel('app.echo.platform/cloud');

  Future<CloudIndexStatus> status(String source, {String? command}) async {
    final value = (await _methods.invokeMapMethod<String, Object?>(
      'cloudIndexStatus',
      {'id': source, 'command': command},
    ))!;
    return CloudIndexStatus(
      value['running'] == true,
      value['scanned'] as int,
      value['count'] as int,
      (value['indexedAt'] as int) > 0,
      value['error'] as String?,
    );
  }

  Future<CloudDirectoryPageData> search(
    String source,
    String query,
    String? cursor,
  ) async {
    final value = (await _methods.invokeMapMethod<String, Object?>(
      'cloudIndexedTracks',
      {'id': source, 'query': query, 'offset': int.tryParse(cursor ?? '') ?? 0},
    ))!;
    return CloudDirectoryPageData([
      for (final row in value['entries'] as List)
        CloudEntry.fromMap(row as Map),
    ], nextCursor: value['next'] as String?);
  }
}

abstract interface class CloudLibrary {
  static CloudLibrary? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const _AndroidCloudLibrary()
      : null;

  Future<CloudSources> sources();
  Future<void> loginWithPassword(
    CloudProvider provider, {
    required String address,
    required String username,
    required String password,
    required bool save,
  });
  Future<void> connect(CloudProvider provider);
  Future<CloudDirectoryPageData> browse(
    CloudSource source, {
    String? folder,
    String? cursor,
  });
  Future<void> remove(CloudSource source);
}

final class _AndroidCloudLibrary implements CloudLibrary {
  const _AndroidCloudLibrary();

  static const _methods = MethodChannel('app.echo.platform/cloud');

  @override
  Future<CloudSources> sources() async {
    final value = (await _methods.invokeMapMethod<String, Object?>('sources'))!;
    return CloudSources(
      entries: [
        for (final row in value['entries'] as List)
          CloudSource.fromMap(row as Map),
      ],
      available: {
        CloudProvider.navidrome,
        CloudProvider.jellyfin,
        CloudProvider.emby,
        CloudProvider.fnMusic,
        CloudProvider.smb,
        CloudProvider.sshfs,
        CloudProvider.webDav,
        CloudProvider.alist,
        if (value['oneDrive'] == true) CloudProvider.oneDrive,
        if (value['googleDrive'] == true) CloudProvider.googleDrive,
      },
    );
  }

  @override
  Future<void> loginWithPassword(
    CloudProvider provider, {
    required String address,
    required String username,
    required String password,
    required bool save,
  }) => _methods.invokeMethod<void>(
    provider.usesWebDav
        ? (save ? 'saveWebDav' : 'testWebDav')
        : provider == CloudProvider.smb
        ? (save ? 'saveSmb' : 'testSmb')
        : (save ? 'saveMedia' : 'testMedia'),
    {
      'kind': provider.name,
      'address': address,
      'username': username,
      'password': password,
    },
  );

  @override
  Future<void> connect(CloudProvider provider) => _methods.invokeMethod<void>(
    provider == CloudProvider.sshfs ? 'mountTree' : 'connect',
    {'kind': provider.name},
  );

  @override
  Future<CloudDirectoryPageData> browse(
    CloudSource source, {
    String? folder,
    String? cursor,
  }) async {
    final value = (await _methods.invokeMapMethod<String, Object?>('browse', {
      'id': source.id,
      'folder': folder,
      'cursor': cursor,
    }))!;
    return CloudDirectoryPageData([
      for (final row in value['entries'] as List)
        CloudEntry.fromMap(row as Map),
    ], nextCursor: value['next'] as String?);
  }

  @override
  Future<void> remove(CloudSource source) =>
      _methods.invokeMethod<void>('remove', {'id': source.id});
}
