import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'broadcast_screens.dart';
import 'broadcast_widgets.dart';
import 'play_station.dart';
import 'radio_categories.dart';
import 'station_tiles.dart';

/// 一个分类或地区的电台：按收听热度排列，滑到底自动读下一页。点一行收听，右侧收藏。
class RadioCategoryPage extends StatefulWidget {
  const RadioCategoryPage({
    super.key,
    required this.library,
    required this.category,
  });

  final BroadcastLibrary library;
  final RadioCategory category;

  @override
  State<RadioCategoryPage> createState() => _RadioCategoryPageState();
}

class _RadioCategoryPageState extends State<RadioCategoryPage> {
  final _stations = <BroadcastStation>[];
  Map<String, BroadcastStation> _saved = const {};
  int _page = 0;
  bool _hasNext = true;
  bool _loading = false;

  /// 翻页追加的电台错开淡入。
  final _reveal = AppendReveal();
  bool _failed = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _loadSaved();
    _more();
  }

  Future<void> _loadSaved() async {
    try {
      _applySaved(await widget.library.stations());
    } catch (_) {
      // 读不到我的电台时只是不显示已收藏，不影响浏览。
    }
  }

  void _applySaved(List<BroadcastStation> stations) {
    if (mounted) {
      setState(() => _saved = {for (final s in stations) s.url: s});
    }
  }

  Future<void> _more() async {
    if (_loading || !_hasNext) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.library.browseRadio(
        tag: widget.category.tag,
        countryCode: widget.category.countryCode,
        page: _page,
      );
      if (!mounted) return;
      final seen = {for (final s in _stations) s.url};
      setState(() {
        _reveal.mark(_stations.length);
        _stations.addAll(page.stations.where((s) => seen.add(s.url)));
        _hasNext = page.hasNext;
        _page++;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _nearEnd(ScrollNotification note) {
    if (note.metrics.extentAfter < 480 && !_failed) _more();
    return false;
  }

  Future<void> _play(BroadcastStation station) async {
    final player = PlayerScope.read(context);
    if (player.track?.id == station.mediaId) {
      player.toggle(selectPhone: true);
      return;
    }
    try {
      await playStation(widget.library, player, station);
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.stationPlaybackFailed);
    }
  }

  Future<void> _favorite(BroadcastStation station) async {
    if (_editing) return;
    setState(() => _editing = true);
    try {
      _applySaved(await widget.library.favoriteStation(station));
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.stationSaveFailed);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Widget _row(BroadcastStation station, PlayerController player) {
    final saved = _saved[station.url];
    final favorited = saved?.favorite ?? false;
    final l10n = context.l10n;
    return StationRow(
      key: ValueKey(station.url),
      station: station,
      playback: stationPlayback(player, saved ?? station),
      onTap: () => _play(saved ?? station),
      trailing: StationAction(
        icon: favorited
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        color: favorited ? const Color(0xFFFF375F) : null,
        label: l10n.playerActionFor(
          favorited ? l10n.unfavorite : l10n.favorite,
          station.name,
        ),
        onTap: _editing ? null : () => _favorite(station),
      ),
    );
  }

  /// 列表下方：读取中、失败可重试、或没有结果。
  Widget? _footer(BuildContext context) {
    final l10n = context.l10n;
    if (_failed) {
      return BroadcastFeedback(
        l10n.stationDirectoryUnavailable,
        onRetry: _more,
      );
    }
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: EchoColors.of(context).fg3,
            ),
          ),
        ),
      );
    }
    if (_stations.isEmpty) return BroadcastFeedback(l10n.noMatchingStations);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final l10n = context.l10n;
    final dock = MediaQuery.paddingOf(context).bottom;
    final footer = _footer(context);
    return BroadcastScreen(
      title: widget.category.label(l10n),
      child: NotificationListener<ScrollNotification>(
        onNotification: _nearEnd,
        child: ListView(
          padding: EdgeInsets.fromLTRB(0, 4, 0, dock + 24),
          children: [
            if (_stations.isNotEmpty)
              BroadcastGroup(
                inset: StationRow.textStart,
                children: [
                  for (final (i, s) in _stations.indexed)
                    _reveal.wrap(i, _row(s, player)),
                ],
              ),
            // 读取中、失败、无结果之间淡入淡出，高度一并过渡。
            Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: KeyedSubtree(
                key: ValueKey((_loading, _failed, _stations.isEmpty)),
                child: footer ?? const SizedBox(width: double.infinity),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
