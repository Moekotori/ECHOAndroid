import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PluginSourceTrack {
  PluginSourceTrack.fromMap(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      artist = data['artist'] as String,
      album = data['album'] as String,
      durationMs = (data['durationMs'] as num).toInt();

  final String id, title, artist, album;
  final int durationMs;

  Map<String, Object> _toQueueMap() => {
    'trackId': id,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
  };
}

enum PluginSourceQueueMode { replace, next, append }

class PluginSourcePage {
  const PluginSourcePage({
    required this.tracks,
    required this.hasMore,
    this.collections = const [],
    this.truncated = false,
  });

  factory PluginSourcePage.fromMap(Map<Object?, Object?> data) =>
      PluginSourcePage(
        tracks: [
          for (final row in data['tracks'] as List)
            PluginSourceTrack.fromMap(row as Map<Object?, Object?>),
        ],
        collections: [
          for (final row in data['collections'] as List? ?? const [])
            PluginSourceCollection.fromMap(row as Map<Object?, Object?>),
        ],
        hasMore: data['hasMore'] == true,
        truncated: data['truncated'] == true,
      );

  final List<PluginSourceTrack> tracks;
  final List<PluginSourceCollection> collections;
  final bool hasMore;
  final bool truncated;
}

class PluginSourceCollection {
  PluginSourceCollection.fromMap(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      kind = data['kind'] as String,
      subtitle = data['subtitle'] as String;

  final String id, title, kind, subtitle;
}

/// Optional metadata of the active native plugin track.
class PluginSourceMedia {
  const PluginSourceMedia();
  static const _methods = MethodChannel('app.echo.platform/plugins');

  static bool isPluginTrack(String id) => id.startsWith('plugin-source:');

  Future<String?> lrc(String trackId) =>
      _methods.invokeMethod<String>('sourceLrc', {'trackId': trackId});

  Future<Uint8List?> artwork(String trackId) =>
      _methods.invokeMethod<Uint8List>('sourceArtwork', {'trackId': trackId});
}

class PluginPackagePreview {
  PluginPackagePreview.fromMap(Map<Object?, Object?> data)
    : _bytes = data['bytes'] as Uint8List,
      host = data['host'] as String,
      id = data['id'] as String,
      name = data['name'] as String,
      version = data['version'] as String,
      requested = List.unmodifiable((data['requested'] as List).cast<String>());

  final Uint8List _bytes;
  final String host, id, name, version;
  final List<String> requested;
}

/// Script runtimes stay behind the platform boundary; UI descriptions are Dart.
abstract interface class PluginRuntime {
  Stream<Map<String, Object?>> get snapshots;
  Future<Map<String, Object?>> start();
  Future<void> setEnabled(String id, bool enabled);
  Future<void> setGrant(String id, String permission, bool granted);
  Future<void> setPreferences(String id, Map<String, Object> values);
  Future<void> delete(String id);
  Future<void> openPage(String id);
  Future<void> action(String id, String action);
  Future<PluginSourcePage> searchSource(String id, String query, int page);
  Future<PluginSourcePage> browseSource(
    String id,
    String? collectionId,
    int page,
  );
  Future<void> playSource(
    String id,
    PluginSourceTrack track, {
    PluginSourcePage? page,
    int? next,
    String? query,
    String? collectionId,
  });
  Future<void> submitSourceQueue(
    String id,
    List<PluginSourceTrack> tracks,
    PluginSourceQueueMode mode,
  );
  Future<String?> importPackage();
  Future<void> install(Uint8List bytes);
  Future<PluginPackagePreview> previewPackageLink(Uri url);
  Future<void> installLinkedPackage(PluginPackagePreview package);
  Future<bool> exportPackage(String id);
  Future<void> updatePlayback(Map<String, Object> snapshot);
  void onTransport(void Function(String command, int? positionMs)? listener);
  Future<void> close();

  static PluginRuntime? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? AndroidPluginRuntime()
      : null;
}

class AndroidPluginRuntime implements PluginRuntime {
  static const _methods = MethodChannel('app.echo.platform/plugins');
  static const _events = EventChannel('app.echo.platform/plugins/state');

  @override
  Stream<Map<String, Object?>> get snapshots => _events
      .receiveBroadcastStream()
      .map((event) => Map<String, Object?>.from(event as Map));
  @override
  Future<Map<String, Object?>> start() async =>
      Map<String, Object?>.from((await _methods.invokeMapMethod('start'))!);
  @override
  Future<void> setEnabled(String id, bool enabled) =>
      _methods.invokeMethod('enable', {'id': id, 'enabled': enabled});
  @override
  Future<void> setGrant(String id, String permission, bool granted) =>
      _methods.invokeMethod('grant', {
        'id': id,
        'permission': permission,
        'granted': granted,
      });
  @override
  Future<void> setPreferences(String id, Map<String, Object> values) =>
      _methods.invokeMethod('preferences', {'id': id, 'values': values});
  @override
  Future<void> delete(String id) => _methods.invokeMethod('delete', {'id': id});
  @override
  Future<void> openPage(String id) => _methods.invokeMethod('open', {'id': id});
  @override
  Future<void> action(String id, String action) =>
      _methods.invokeMethod('action', {'id': id, 'action': action});
  @override
  Future<PluginSourcePage> searchSource(
    String id,
    String query,
    int page,
  ) async {
    final data = (await _methods.invokeMapMethod<Object?, Object?>(
      'searchSource',
      {'id': id, 'query': query, 'page': page},
    ))!;
    return PluginSourcePage.fromMap(data);
  }

  @override
  Future<PluginSourcePage> browseSource(
    String id,
    String? collectionId,
    int page,
  ) async => PluginSourcePage.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('browseSource', {
      'id': id,
      'collectionId': collectionId,
      'page': page,
    }))!,
  );

  @override
  Future<void> playSource(
    String id,
    PluginSourceTrack track, {
    PluginSourcePage? page,
    int? next,
    String? query,
    String? collectionId,
  }) => _methods.invokeMethod('playSource', {
    'id': id,
    ...track._toQueueMap(),
    if (page != null) ...{
      'tracks': [for (final item in page.tracks) item._toQueueMap()],
      'index': page.tracks.indexOf(track),
      if (page.hasMore && next != null)
        'continuation': {
          'page': next,
          'query': ?query,
          'collectionId': ?collectionId,
        },
    },
  });
  @override
  Future<void> submitSourceQueue(
    String id,
    List<PluginSourceTrack> tracks,
    PluginSourceQueueMode mode,
  ) => _methods.invokeMethod('submitSourceQueue', {
    'id': id,
    'mode': mode.name,
    'tracks': [for (final track in tracks) track._toQueueMap()],
  });
  @override
  Future<String?> importPackage() => _methods.invokeMethod<String>('import');
  @override
  Future<void> install(Uint8List bytes) =>
      _methods.invokeMethod('install', {'bytes': bytes});
  @override
  Future<PluginPackagePreview> previewPackageLink(Uri url) async =>
      PluginPackagePreview.fromMap(
        (await _methods.invokeMapMethod<Object?, Object?>(
          'previewPackageLink',
          {'url': url.toString()},
        ))!,
      );
  @override
  Future<void> installLinkedPackage(PluginPackagePreview package) =>
      _methods.invokeMethod('installLinkedPackage', {'bytes': package._bytes});
  @override
  Future<bool> exportPackage(String id) async =>
      await _methods.invokeMethod<bool>('export', {'id': id}) ?? false;
  @override
  Future<void> updatePlayback(Map<String, Object> snapshot) =>
      _methods.invokeMethod('playback', snapshot);
  @override
  void onTransport(void Function(String command, int? positionMs)? listener) {
    _methods.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method != 'transport') return;
              final args = Map<String, Object?>.from(call.arguments as Map);
              listener(
                args['command'] as String,
                (args['positionMs'] as num?)?.toInt(),
              );
            },
    );
  }

  @override
  Future<void> close() async {
    onTransport(null);
    await _methods.invokeMethod<void>('stop');
  }
}
