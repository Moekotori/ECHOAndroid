import 'package:material_ui/material_ui.dart';

/// 电台播放页看到的状态。真实会话由 [LiveRadioDeck] 从播放器和电台库拼出，
/// 样例由 `lib/preview/sample_radio_deck.dart` 提供，页面本身不分真假。
abstract class RadioDeck implements Listenable {
  /// 调谐刻度上的电台：我的电台，正在收听的台不在其中时排在最前。
  List<RadioChannel> get channels;

  /// 正在收听的台在 [channels] 里的位置；没有在听电台时为 -1。
  int get current;

  RadioStatus get status;

  /// 当前台的累计收听时长：换台归零，暂停时停表。
  Duration get listened;

  /// 当前台推送过的节目或歌名，最新在前；第一条就是正在播出。
  List<OnAirEntry> get onAir;

  /// 解码器报告的采样率；拿不到时为空。
  int? get sampleRateHz;

  /// 睡眠定时：0 为关闭，正数为分钟。
  int get sleepMinutes;

  /// 换到 [channels] 里的第 [index] 台。
  Future<void> tune(int index);

  void toggle();

  Future<void> toggleFavorite();
}

enum RadioStatus { live, paused, tuning, failed }

@immutable
class RadioChannel {
  const RadioChannel({
    required this.id,
    required this.name,
    required this.genre,
    required this.hue,
    this.frequency,
    this.host,
    this.codec,
    this.favorite = false,
  });

  /// 由完整台名拆出调频频率：「广州交通广播 FM106.1」→ 台名「广州交通广播」、频率 106.1。
  factory RadioChannel.named({
    required String id,
    required String name,
    required String genre,
    required double hue,
    String? host,
    String? codec,
    bool favorite = false,
  }) {
    final split = splitFrequency(name);
    return RadioChannel(
      id: id,
      name: split.name,
      genre: genre,
      hue: hue,
      frequency: split.frequency,
      host: host,
      codec: codec,
      favorite: favorite,
    );
  }

  final String id, name, genre;

  /// 封面色相，页面强调色由它派生。
  final double hue;

  /// 调频频率（例如 `99.3`）；网络台为空。
  final String? frequency;
  final String? host;
  final String? codec;
  final bool favorite;

  /// 调谐刻度下的短标签：调频台写频率，网络台取台名的第一个词。
  String get mark {
    if (frequency case final f?) return f;
    final word = name.trim().split(RegExp(r'\s+')).first;
    return word.runes.length > 6
        ? String.fromCharCodes(word.runes.take(5))
        : word;
  }

  RadioChannel withFavorite(bool value) => RadioChannel(
    id: id,
    name: name,
    genre: genre,
    hue: hue,
    frequency: frequency,
    host: host,
    codec: codec,
    favorite: value,
  );
}

@immutable
class OnAirEntry {
  const OnAirEntry(this.title, this.at);
  final String title;
  final DateTime at;
}

final _frequency = RegExp(
  r'\s*[(（]?\s*(?:FM|调频)\s*(\d{2,3}(?:\.\d{1,2})?)\s*(?:MHz)?\s*[)）]?\s*$',
  caseSensitive: false,
);

/// 台名末尾带调频频率（87.5–108 MHz）时拆开；没有或不在波段内时原样返回。
({String name, String? frequency}) splitFrequency(String raw) {
  final name = raw.trim();
  final match = _frequency.firstMatch(name);
  final value = double.tryParse(match?.group(1) ?? '');
  if (match == null || value == null || value < 87.5 || value > 108) {
    return (name: name, frequency: null);
  }
  final rest = name.substring(0, match.start).trim();
  return (name: rest.isEmpty ? name : rest, frequency: match.group(1));
}
