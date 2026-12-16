import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../broadcast/play_station.dart';
import '../broadcast/recommended_stations.dart';
import '../broadcast/station_artwork.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import 'radio_deck.dart';
import 'radio_on_air_log.dart';

/// 真实会话：播放状态来自 [PlayerController]，电台列表和收藏来自 [BroadcastLibrary]。
/// 电台页打开时创建，关闭时释放；推送的节目记录在跟随播放器的 [RadioOnAirLog] 里。
class LiveRadioDeck extends ChangeNotifier implements RadioDeck {
  LiveRadioDeck({
    required this.player,
    required this.options,
    required this.library,
    required this.onFailed,
  }) : _log = RadioOnAirLog.of(player) {
    player.addListener(_sync);
    options.addListener(notifyListeners);
    _log.addListener(notifyListeners);
    _sync();
    unawaited(_load());
  }

  final PlayerController player;
  final PlayerOptions options;

  /// 网页和样例模式没有电台库，只显示正在收听的台，不能换台和收藏。
  final BroadcastLibrary? library;

  /// 换台或收藏失败，由页面提示。
  final VoidCallback onFailed;

  final RadioOnAirLog _log;
  List<BroadcastStation> _saved = const [];
  List<BroadcastStation> _stations = const [];
  List<RadioChannel> _channels = const [];
  int _current = -1;
  String? _trackId, _tuningTo;
  final _listened = Stopwatch();
  bool _disposed = false;

  @override
  List<RadioChannel> get channels => _channels;

  @override
  int get current => _current;

  @override
  RadioStatus get status {
    if (player.hasError) return RadioStatus.failed;
    if (_tuningTo != null || player.buffering) return RadioStatus.tuning;
    return player.playing ? RadioStatus.live : RadioStatus.paused;
  }

  @override
  Duration get listened => _listened.elapsed;

  @override
  List<OnAirEntry> get onAir {
    if (_current < 0) return const [];
    final station = _stations[_current];
    return _log.entries(station.id, stationName: station.name);
  }

  @override
  int? get sampleRateHz =>
      player.nativeState.sourceSampleRateHz ?? player.nativeState.sampleRateHz;

  @override
  int get sleepMinutes => options.sleep > 0 ? options.sleep : 0;

  Future<void> _load() async {
    final library = this.library;
    if (library == null) return;
    try {
      _saved = await library.stations();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _rebuild();
    notifyListeners();
  }

  void _sync() {
    final id = player.isRadio ? player.track?.id : null;
    if (id != _trackId) {
      _trackId = id;
      _listened
        ..stop()
        ..reset();
      if (id == _tuningTo) _tuningTo = null;
      _rebuild();
    }
    if (status == RadioStatus.live) {
      _listened.start();
    } else {
      _listened.stop();
    }
    notifyListeners();
  }

  /// 刻度上的台：我的电台按原顺序；正在听的台不在其中时排在最前。
  void _rebuild() {
    final id = _trackId;
    final stations = [..._saved];
    var current = id == null ? -1 : stations.indexWhere((s) => s.mediaId == id);
    if (id != null && current < 0) {
      stations.insert(0, _stationFor(id));
      current = 0;
    }
    _stations = stations;
    _current = current;
    _channels = [
      for (final s in stations)
        RadioChannel.named(
          id: s.id,
          name: s.name,
          genre: stationGenre(s),
          host: Uri.tryParse(s.url)?.host,
          hue: stationTrack(s).cover.hue,
          codec: s.codec,
          favorite: s.favorite,
        ),
    ];
  }

  /// 不在我的电台里的台：先找内置推荐台，再退回播放器上的曲目（标题是台名）。
  BroadcastStation _stationFor(String mediaId) {
    final id = mediaId.substring('radio:'.length);
    for (final s in [...guangzhouStations, ...recommendedStations]) {
      if (s.id == id) return s;
    }
    final track = player.track;
    return BroadcastStation(
      id: id,
      name: track?.title ?? '',
      url: '',
      genre: track?.artist ?? '',
    );
  }

  @override
  Future<void> tune(int index) async {
    final library = this.library;
    if (library == null || index < 0 || index >= _stations.length) return;
    if (index == _current) return;
    final station = _stations[index];
    _tuningTo = station.mediaId;
    notifyListeners();
    try {
      await playStation(library, player, station);
    } catch (_) {
      if (_disposed) return;
      _tuningTo = null;
      notifyListeners();
      onFailed();
    }
  }

  @override
  void toggle() => player.toggle();

  @override
  Future<void> toggleFavorite() async {
    final library = this.library;
    if (library == null || _current < 0) return;
    try {
      _saved = await library.favoriteStation(_stations[_current]);
    } catch (_) {
      if (!_disposed) onFailed();
      return;
    }
    if (_disposed) return;
    _rebuild();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    player.removeListener(_sync);
    options.removeListener(notifyListeners);
    _log.removeListener(notifyListeners);
    super.dispose();
  }
}
