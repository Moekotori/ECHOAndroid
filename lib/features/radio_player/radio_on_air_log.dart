import 'package:material_ui/material_ui.dart';

import '../player/player_controller.dart';
import 'radio_deck.dart';

/// 电台推送的节目或歌名的收听记录，按电台分开，最新在前。
///
/// 挂在播放器上（每个 [PlayerController] 一份），第一次打开电台页后一直跟着播放器记录，
/// 关掉电台页、切到别的台再回来都还在。只存在内存里，记录的是收到的时间。
class RadioOnAirLog extends ChangeNotifier {
  RadioOnAirLog._(this._player) {
    _player.addListener(_record);
    _record();
  }

  static final _logs = Expando<RadioOnAirLog>();

  static RadioOnAirLog of(PlayerController player) =>
      _logs[player] ??= RadioOnAirLog._(player);

  static const _perStation = 40, _stations = 16;

  final PlayerController _player;
  final _entries = <String, List<OnAirEntry>>{};

  /// [stationId] 收到过的标题，不含与台名相同的那条（没有节目信息时原生层报的就是台名）。
  List<OnAirEntry> entries(String stationId, {required String stationName}) {
    final name = stationName.trim();
    return [
      for (final entry in _entries[stationId] ?? const <OnAirEntry>[])
        if (entry.title != name) entry,
    ];
  }

  void _record() {
    final id = _player.track?.id;
    if (id == null || !id.startsWith('radio:')) return;
    final title = _player.nativeState.title?.trim() ?? '';
    if (title.isEmpty) return;
    final station = id.substring('radio:'.length);
    final list = _entries.remove(station) ?? <OnAirEntry>[];
    // 重新插入，让最近收听的台排在后面，超出上限时先丢最久没听的台。
    _entries[station] = list;
    if (_entries.length > _stations) _entries.remove(_entries.keys.first);
    if (list.isNotEmpty && list.first.title == title) return;
    list.insert(0, OnAirEntry(title, DateTime.now()));
    if (list.length > _perStation) list.removeLast();
    notifyListeners();
  }
}
