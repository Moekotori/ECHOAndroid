import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../design/cover_art.dart';
import '../features/broadcast/recommended_stations.dart';
import '../features/radio_player/radio_deck.dart';

/// 电台页的样例会话：广州推荐电台加一个网络台，换台先调谐约一秒再进入直播，
/// 几个台带推送的节目记录。用于 `tool/radio_player_preview.dart` 和测试。
class SampleRadioDeck extends ChangeNotifier implements RadioDeck {
  SampleRadioDeck({
    int current = 2,
    RadioStatus status = RadioStatus.live,
    this.sleepMinutes = 0,
    this.tuneDelay = const Duration(milliseconds: 1100),
  }) : _current = current.clamp(0, _samples.length - 1),
       _status = status {
    if (status == RadioStatus.live) _listened.start();
  }

  static final _samples = [
    for (final (i, s) in guangzhouStations.take(6).indexed)
      RadioChannel.named(
        id: s.id,
        name: s.name,
        genre: s.genre,
        codec: s.codec ?? 'MP3',
        hue: coverHues[(i * 5 + 2) % coverHues.length],
        favorite: i == 0 || i == 2,
      ),
    RadioChannel.named(
      id: 'sample-lofi',
      name: 'Lofi Hours',
      genre: 'Lo-fi · 电子',
      codec: 'AAC',
      hue: coverHues[9],
      favorite: true,
    ),
  ];

  static List<OnAirEntry> _log(List<(int, String)> items) => [
    for (final (minutesAgo, title) in items)
      OnAirEntry(title, DateTime.now().subtract(Duration(minutes: minutesAgo))),
  ];

  late final _onAir = <String, List<OnAirEntry>>{
    _samples[0].id: _log([(4, '午间新闻眼'), (34, '健康有约')]),
    _samples[2].id: _log([
      (3, '午后音乐厅'),
      (24, '粤语金曲时间'),
      (50, '新歌速递'),
      (65, '整点新闻'),
    ]),
    _samples[3].id: _log([(9, '财经早知道')]),
    _samples[6].id: _log([
      (1, 'Kisuke — Slow Tide'),
      (4, 'Mono Garden — Paper Rain'),
      (8, 'Hollow Pines — Window Seat'),
    ]),
  };

  final Duration tuneDelay;
  @override
  final int sleepMinutes;

  late List<RadioChannel> _channels = [..._samples];
  int _current;
  RadioStatus _status;
  final _listened = Stopwatch();
  var _listenedBase = const Duration(minutes: 12, seconds: 34);
  Timer? _tuning;

  @override
  List<RadioChannel> get channels => _channels;

  @override
  int get current => _current;

  @override
  RadioStatus get status => _status;

  @override
  Duration get listened => _listenedBase + _listened.elapsed;

  @override
  List<OnAirEntry> get onAir => _onAir[_channels[_current].id] ?? const [];

  @override
  int? get sampleRateHz => _status == RadioStatus.tuning ? null : 44100;

  @override
  Future<void> tune(int index) async {
    if (index == _current || index < 0 || index >= _channels.length) return;
    _current = index;
    _status = RadioStatus.tuning;
    _listenedBase = Duration.zero;
    _listened
      ..stop()
      ..reset();
    notifyListeners();
    _tuning?.cancel();
    _tuning = Timer(tuneDelay, () {
      _status = RadioStatus.live;
      _listened.start();
      notifyListeners();
    });
  }

  @override
  void toggle() {
    if (_status == RadioStatus.tuning) return;
    _status = _status == RadioStatus.live
        ? RadioStatus.paused
        : RadioStatus.live;
    _status == RadioStatus.live ? _listened.start() : _listened.stop();
    notifyListeners();
  }

  @override
  Future<void> toggleFavorite() async {
    final channel = _channels[_current];
    _channels = [..._channels]
      ..[_current] = channel.withFavorite(!channel.favorite);
    notifyListeners();
  }

  @override
  void dispose() {
    _tuning?.cancel();
    super.dispose();
  }
}
