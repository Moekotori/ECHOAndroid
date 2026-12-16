import 'dart:async';

import 'package:echo_link/echo_link.dart';

import 'package:echo_platform/echo_platform.dart';

import '../features/connect/remote_controller.dart';
import '../features/connect/remote_mini_player.dart' show pcCover;
import '../features/library/track.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/player/player_controller.dart';

/// 把小组件需要、原生读不到的内容推给 Android：当前歌的歌词和封面色相，
/// 以及遥控模式下电脑正在播放的歌。小组件上的电脑按键经这里发回会话。
class HomeWidgetSync {
  HomeWidgetSync({
    required this.player,
    required this.remote,
    required this.lyrics,
    required this.remoteLyrics,
    this.widgets = const HomeScreenWidgets(),
  });

  final PlayerController player;
  final RemoteController remote;
  final Future<List<LyricLine>> Function(Track track) lyrics;
  final Future<List<LyricLine>> Function(String trackId) remoteLyrics;
  final HomeScreenWidgets widgets;

  String? _localKey;
  (CompanionSession?, String, bool)? _lyricsKey;
  bool _lyricsPlaced = false;
  int _request = 0;
  HomeWidgetRemote? _sent;
  final _sinceSent = Stopwatch();

  void start() {
    player.addListener(_syncLocal);
    remote.addListener(_syncRemote);
    widgets.bindCommands(
      _command,
      onLyricsPlaced: (placed) {
        _lyricsPlaced = placed;
        _syncLyrics();
      },
    );
    unawaited(widgets.refreshPlacement());
    _syncLocal();
    _syncRemote();
  }

  void dispose() {
    player.removeListener(_syncLocal);
    remote.removeListener(_syncRemote);
    _request++;
    widgets.bindCommands(null);
    if (_sent != null) unawaited(widgets.setRemote(null));
  }

  void _syncLocal() {
    final track = player.track;
    final key = player.nativeState.trackId;
    _syncLyrics();
    if (track == null || key == null || key == _localKey) return;
    _localKey = key;
    unawaited(widgets.setTrack(key, hue: track.cover.hue));
  }

  void _syncRemote() {
    final now = remote.remoteMode && remote.canUseRemoteMode
        ? remote.connectedPlayback
        : null;
    if (now == null) {
      if (_sent == null) return;
      _sent = null;
      _syncLyrics();
      unawaited(widgets.setRemote(null));
      return;
    }
    final key = 'pc:${now.trackId ?? '${now.title}\u0000${now.artist}'}';
    final elapsed = now.playing
        ? DateTime.now().difference(remote.receivedAt).inMilliseconds
        : 0;
    final next = HomeWidgetRemote(
      device: now.device,
      trackId: key,
      title: now.title,
      artist: now.artist,
      playing: now.playing,
      positionMs: (now.positionMs + elapsed * now.playbackRate).round(),
      durationMs: now.durationMs,
      playbackRate: now.playbackRate,
      hue: pcCover(now).hue,
      canNext: now.canNext,
      canPrevious: now.canPrevious,
    );
    _syncLyrics();
    if (!_changed(next)) return;
    _sent = next;
    _sinceSent
      ..reset()
      ..start();
    unawaited(widgets.setRemote(next));
  }

  void refreshLyrics(String trackId) {
    if (_lyricsKey?.$1 != null || _lyricsKey?.$2 != trackId) return;
    _lyricsKey = null;
    _syncLyrics();
  }

  void _syncLyrics() {
    final pc = remote.remoteMode ? remote.connectedPlayback : null;
    final track = player.track;
    final id = pc == null ? player.nativeState.trackId : pc.trackId;
    final key = _lyricsPlaced && id != null
        ? (
            pc == null ? null : remote.companion,
            pc == null ? id : 'pc:$id',
            pc == null && player.nativeState.sourceMetadataReady,
          )
        : null;
    if (key == _lyricsKey) return;
    _lyricsKey = key;
    _request++;
    if (key == null || id == null) return;
    if (pc != null) {
      _pushLyrics(key.$2, () => remoteLyrics(id));
    } else if (track != null) {
      _pushLyrics(key.$2, () => lyrics(track));
    }
  }

  /// 状态轮询很频繁；只有歌、播放状态变了，或进度偏离推算 3 秒以上才重发。
  bool _changed(HomeWidgetRemote next) {
    final sent = _sent;
    if (sent == null ||
        sent.trackId != next.trackId ||
        sent.title != next.title ||
        sent.artist != next.artist ||
        sent.device != next.device ||
        sent.playing != next.playing ||
        sent.playbackRate != next.playbackRate ||
        sent.durationMs != next.durationMs ||
        sent.canNext != next.canNext ||
        sent.canPrevious != next.canPrevious) {
      return true;
    }
    final predicted =
        sent.positionMs +
        (sent.playing ? _sinceSent.elapsedMilliseconds * sent.playbackRate : 0);
    return (predicted - next.positionMs).abs() > 3000;
  }

  void _pushLyrics(String key, Future<List<LyricLine>> Function() load) {
    final request = _request;
    unawaited(() async {
      List<LyricLine> lines;
      try {
        lines = await load();
      } on Object {
        lines = const [];
      }
      if (request != _request) return;
      await widgets.setTrack(
        key,
        lyrics: [
          for (final line in lines)
            if (line.text.trim().isNotEmpty)
              (atMs: line.at.inMilliseconds, text: line.text),
        ],
      );
    }());
  }

  void _command(String action) {
    switch (action) {
      case 'toggle':
        remote.toggle();
      case 'next':
        remote.skip(1);
      case 'previous':
        remote.skip(-1);
    }
  }
}
