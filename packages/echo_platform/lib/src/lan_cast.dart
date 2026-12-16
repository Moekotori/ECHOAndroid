import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 局域网里的 DLNA 渲染器或 Chromecast。
@immutable
class LanRenderer {
  const LanRenderer({
    required this.id,
    required this.name,
    required this.kind,
    this.model,
    this.host,
  });

  factory LanRenderer.fromMap(Map data) => LanRenderer(
    id: data['id'] as String,
    name: data['name'] as String,
    kind: data['kind'] as String,
    model: data['model'] as String?,
    host: data['host'] as String?,
  );

  final String id, name;

  /// `dlna` 或 `chromecast`。
  final String kind;
  final String? model;
  final String? host;
}

/// 正在投放的渲染器与远端播放状态。进度是收到时的采样，界面按 [receivedAt] 推算。
@immutable
class LanCastSession {
  const LanCastSession({
    required this.renderer,
    required this.index,
    required this.count,
    required this.playing,
    required this.positionMs,
    required this.durationMs,
    required this.receivedAt,
    this.trackId,
    this.title,
    this.artist,
    this.album,
    this.localArtwork = false,
    this.volume,
  });

  final LanRenderer renderer;
  final int index, count, positionMs, durationMs;
  final bool playing;
  final DateTime receivedAt;
  final String? trackId, title, artist, album;
  final bool localArtwork;

  /// 0–1；渲染器还没回报音量时为 null。
  final double? volume;

  bool get canNext => index + 1 < count;
  bool get canPrevious => index > 0;

  int positionAt(DateTime now) {
    final p = playing
        ? positionMs + now.difference(receivedAt).inMilliseconds
        : positionMs;
    return durationMs > 0 ? p.clamp(0, durationMs) : (p < 0 ? 0 : p);
  }
}

@immutable
class LanCastState {
  const LanCastState({
    this.scanning = false,
    this.permissionRequired = false,
    this.devices = const [],
    this.active,
  });

  factory LanCastState.fromMap(Map data) {
    final active = data['active'];
    return LanCastState(
      scanning: data['scanning'] == true,
      permissionRequired: data['permissionRequired'] == true,
      devices: [
        for (final d in data['devices'] as List? ?? const [])
          LanRenderer.fromMap(d as Map),
      ],
      active: active is Map
          ? LanCastSession(
              renderer: LanRenderer.fromMap(active),
              index: active['index'] as int? ?? 0,
              count: active['count'] as int? ?? 0,
              trackId: active['trackId'] as String?,
              title: active['title'] as String?,
              artist: active['artist'] as String?,
              album: active['album'] as String?,
              localArtwork: active['localArtwork'] == true,
              playing: active['playing'] == true,
              positionMs: (active['positionMs'] as num?)?.toInt() ?? 0,
              durationMs: (active['durationMs'] as num?)?.toInt() ?? 0,
              volume: (active['volume'] as num?)?.toDouble(),
              receivedAt: DateTime.now(),
            )
          : null,
    );
  }

  final bool scanning;
  final bool permissionRequired;
  final List<LanRenderer> devices;
  final LanCastSession? active;
}

/// 投放失败的原因：`rendererMissing`、`unsupportedSource`、`unsupportedFormat`、
/// `noLan`、`nothingToCast`、`castFailed`。
class LanCastException implements Exception {
  const LanCastException(this.code, [this.detail]);
  final String code;
  final String? detail;
  @override
  String toString() => 'LanCastException($code, $detail)';
}

/// Android 原生 DLNA / Chromecast 投放：发现、推流本机曲库原文件、控制与状态跟随。
class LanCast {
  const LanCast._();

  static LanCast? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const LanCast._()
      : null;

  static const _methods = MethodChannel('app.echo.platform/cast');
  static const _events = EventChannel('app.echo.platform/cast/events');
  static final _states = _events.receiveBroadcastStream().map(
    (event) => LanCastState.fromMap(event as Map),
  );

  Stream<LanCastState> get states => _states;

  Future<void> scan() => _methods.invokeMethod('scan');
  Future<void> stopScan() => _methods.invokeMethod('stopScan');

  /// 原生层校验手机队列与当前曲目，从该播放位置开始投送。
  Future<void> cast({
    required String rendererId,
    required String trackId,
    required int queueRevision,
    required int? queueIndex,
  }) => _castTo({
    'rendererId': rendererId,
    'trackId': trackId,
    'queueRevision': queueRevision,
    if (queueIndex != null) 'queueIndex': queueIndex,
  });

  /// 将活动投放队列从当前曲目和进度切到另一个渲染器。
  Future<void> moveTo(String rendererId, int positionMs) =>
      _castTo({'rendererId': rendererId, 'positionMs': positionMs});

  Future<void> _castTo(Map<String, Object> arguments) async {
    try {
      await _methods.invokeMethod('cast', arguments);
    } on PlatformException catch (e) {
      throw LanCastException(e.code, e.message);
    }
  }

  Future<void> playPause() => _methods.invokeMethod('playPause');
  Future<void> skip(int delta) =>
      _methods.invokeMethod('skip', {'delta': delta});
  Future<void> seek(int positionMs) =>
      _methods.invokeMethod('seek', {'positionMs': positionMs});
  Future<void> setVolume(double volume) =>
      _methods.invokeMethod('setVolume', {'volume': volume});
  Future<void> stop() => _methods.invokeMethod('stop');
}
