import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../l10n/localization.dart';
import '../../library/track.dart';
import '../../player/player_controller.dart';
import '../../../design/echo_dialog.dart';

extension CastSessionIdentity on LanCastSession {
  Object get outputKey => (renderer.kind, renderer.id);
  Object get playbackKey => (outputKey, index, trackId ?? title, durationMs);
}

/// 「播放到」里的 DLNA / Chromecast 输出，由应用装配持有。
///
/// 原生层从当前曲目创建投送队列、代理音频并跟随远端切歌。回到本机时停止远端。
class CastOutputs extends ChangeNotifier {
  CastOutputs(this._cast, {required this.player, this.onStarted})
    : _localPlaying = player.playing {
    player.addListener(_watchLocal);
  }

  final LanCast _cast;
  final PlayerController player;
  final VoidCallback? onStarted;

  LanCastState _state = const LanCastState();
  StreamSubscription<LanCastState>? _states;
  bool _busy = false;
  bool _disposed = false;
  bool _localPlaying;
  int _discoveryUsers = 0;
  Future<void>? _stopping;

  /// 投放期间用户在手机上重新开始播放：本机收回输出，停止远端，避免两处同时出声。
  void _watchLocal() {
    final playing = player.playing;
    final resumed = playing && !_localPlaying;
    _localPlaying = playing;
    if (resumed && active != null) {
      unawaited(stop());
    }
  }

  bool get scanning => _state.scanning;
  bool get permissionRequired => _state.permissionRequired;
  List<LanRenderer> get devices {
    final renderer = active?.renderer;
    return renderer == null || _state.devices.any((d) => d.id == renderer.id)
        ? _state.devices
        : [..._state.devices, renderer];
  }

  LanCastSession? get active => _state.active;
  bool get busy => _busy;

  Track? get nowPlaying {
    final session = active;
    final id = session?.trackId;
    if (session == null || id == null) return null;
    final local = player.track;
    if (local?.id == id) return local;
    return Track(
      id: id,
      title: session.title ?? '',
      artist: session.artist ?? '',
      album: session.album ?? '',
      duration: Duration(milliseconds: session.durationMs),
      quality: const AudioQuality.lossy('', ''),
      cover: CoverArt(
        id.hashCode,
        localTrackId: session.localArtwork ? id : null,
      ),
      indexKey: '',
    );
  }

  bool get canCastPhoneTrack =>
      player.track != null && player.nativeState.linkTrackId == null;

  /// 订阅原生状态；首次进入互联页时调用。
  void attach() {
    _states ??= _cast.states.listen((state) {
      _state = state;
      if (!_disposed) notifyListeners();
    });
  }

  void scan() {
    attach();
    unawaited(_cast.scan());
  }

  /// Echo Link 与投屏共用局域网权限，授权后恢复仍在前台的投屏搜索。
  void onNetworkGranted() {
    if (!_disposed && _discoveryUsers > 0 && permissionRequired) scan();
  }

  Future<bool> requestNetworkAccess() async {
    // An explicit tap requests access. Discovery can be stopped while the dialog is open.
    try {
      final granted = await const AppPermissions().requestLocalNetwork();
      if (granted && !_disposed && _discoveryUsers > 0) scan();
      return granted;
    } on Exception {
      return false;
    }
  }

  VoidCallback startDiscovery() {
    if (_discoveryUsers++ == 0) scan();
    return () {
      if (!_disposed && --_discoveryUsers == 0) unawaited(_cast.stopScan());
    };
  }

  /// 投放当前播放的队列。返回失败原因，成功时为 null。
  Future<LanCastException?> castTo(LanRenderer renderer) async {
    if (_busy) return const LanCastException('castFailed');
    _busy = true;
    notifyListeners();
    try {
      if (active case final session?) {
        if (session.renderer.id != renderer.id) {
          await _cast.moveTo(renderer.id, session.positionAt(DateTime.now()));
        }
        return null;
      }
      final track = player.track;
      if (track == null) return const LanCastException('nothingToCast');
      if (!canCastPhoneTrack) {
        return const LanCastException('unsupportedSource');
      }
      final state = player.nativeState;
      await _cast.cast(
        rendererId: renderer.id,
        trackId: track.id,
        queueRevision: state.queueRevision,
        queueIndex: state.queueIndex,
      );
      if (!_disposed) onStarted?.call();
      return null;
    } on LanCastException catch (e) {
      return e;
    } on Exception catch (e) {
      return LanCastException('castFailed', '$e');
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void toggle() => unawaited(_cast.playPause());
  void skip(int delta) => unawaited(_cast.skip(delta));
  void seek(int positionMs) => unawaited(_cast.seek(positionMs));
  void setVolume(double volume) => unawaited(_cast.setVolume(volume));
  Future<void> stop() => _stopping ??= _cast.stop().whenComplete(() {
    _stopping = null;
  });

  @override
  void dispose() {
    _disposed = true;
    player.removeListener(_watchLocal);
    if (_discoveryUsers > 0) unawaited(_cast.stopScan());
    unawaited(_states?.cancel());
    super.dispose();
  }
}

Future<void> requestCastNetworkAccess(
  BuildContext context,
  CastOutputs cast,
) async {
  if (await cast.requestNetworkAccess() || !context.mounted) return;
  final l10n = context.l10n;
  final openSettings = await showEchoDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.permissions),
      content: Text(l10n.castLocalNetworkPermission),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(l10n.settings),
        ),
      ],
    ),
  );
  if (openSettings == true) await const AppPermissions().openSettings();
}

/// 投放失败时给用户看的原因。
String castErrorLabel(BuildContext context, LanCastException e, String name) {
  final l10n = context.l10n;
  return switch (e.code) {
    'unsupportedSource' => l10n.castUnsupportedSource,
    'unsupportedFormat' => switch (e.detail) {
      'dsd_not_supported' => l10n.castDsdOnTv,
      'no_avtransport' => l10n.castNoControl,
      _ => l10n.castUnsupportedFormat(name),
    },
    'clippedTrack' => l10n.castClippedTrack,
    'localNetworkPermission' => l10n.castLocalNetworkPermission,
    'noLan' => l10n.castNoLan,
    'rendererMissing' => l10n.castRendererMissing(name),
    'nothingToCast' => l10n.castNothing,
    'queueChanged' => l10n.queueChanged,
    _ => l10n.castFailed(name),
  };
}
