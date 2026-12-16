import 'dart:async';

import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/presence.dart';
import '../../design/search_field.dart';
import '../../design/snap_physics.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../player/player_controller.dart';
import 'broadcast_widgets.dart';
import 'play_station.dart';
import 'radio_categories.dart';
import 'radio_category_page.dart';
import 'recommended_stations.dart';
import 'station_artwork.dart';
import 'station_tiles.dart';
import '../../l10n/localization.dart';

/// 网络电台：搜索、我的电台、按类型和地区发现、精选横排和广州及广东电台。添加入口在互联页标题栏，
/// 经 [RadioPageState.add] 打开。
class RadioPage extends StatefulWidget {
  const RadioPage({super.key, required this.library, this.memoryKey = 'radio'});

  final String memoryKey;

  final BroadcastLibrary library;

  @override
  State<RadioPage> createState() => RadioPageState();
}

class RadioPageState extends State<RadioPage> {
  final _search = TextEditingController();
  late final _memory = PageMemory.maybeOf(context);
  final _position = RememberedScroll();
  Map<String, BroadcastStation> _saved = const {};
  List<BroadcastStation>? _results;
  String _query = '';
  bool _loadingSaved = true;
  bool _savedFailed = false;
  bool _searching = false;
  bool _searchFailed = false;
  bool _editing = false;
  Timer? _delay;
  int _searchGeneration = 0;

  void _applySaved(List<BroadcastStation> stations) {
    if (mounted) {
      setState(
        () => _saved = {for (final station in stations) station.url: station},
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
    if (_memory?.read<String>('${widget.memoryKey}/query') case final query?
        when query.isNotEmpty) {
      _search.text = query;
      unawaited(_searchFor(query));
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _search.dispose();
    _position.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadingSaved = true;
      _savedFailed = false;
    });
    try {
      final stations = await widget.library.stations();
      _applySaved(stations);
    } catch (_) {
      if (mounted) setState(() => _savedFailed = true);
    } finally {
      if (mounted) setState(() => _loadingSaved = false);
    }
  }

  void _changed(String value) {
    _delay?.cancel();
    final query = value.trim();
    _memory?.write('${widget.memoryKey}/query', query);
    if (query.isEmpty) {
      _searchFor('');
      return;
    }
    _searchGeneration++;
    setState(() {
      _query = query;
      _searching = true;
      _searchFailed = false;
      _results = null;
    });
    _delay = Timer(const Duration(milliseconds: 250), () => _searchFor(query));
  }

  Future<void> _searchFor(String value) async {
    _delay?.cancel();
    final query = value.trim();
    final generation = ++_searchGeneration;
    setState(() {
      _query = query;
      _searching = query.isNotEmpty;
      _searchFailed = false;
      _results = null;
    });
    if (query.isEmpty) return;
    try {
      final results = await widget.library.searchRadio(query);
      if (mounted && generation == _searchGeneration) {
        setState(() => _results = results);
      }
    } catch (_) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searchFailed = true);
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  /// 打开添加电台对话框；读取或保存进行中时不响应。
  Future<void> add() async {
    if (_loadingSaved || _editing) return;
    await _add();
  }

  Future<void> _add() => showBroadcastInput(
    context,
    title: context.l10n.addStation,
    addressLabel: context.l10n.streamAddress,
    submitLabel: context.l10n.save,
    errorMessage: context.l10n.stationSaveError,
    includeName: true,
    submit: (name, url) async {
      final stations = await widget.library.addStation(name, url);
      _applySaved(stations);
    },
  );

  Future<void> _edit(Future<List<BroadcastStation>> Function() save) async {
    if (_editing) return;
    setState(() => _editing = true);
    try {
      final stations = await save();
      _applySaved(stations);
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.stationSaveFailed);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _play(BroadcastStation station) async {
    final player = PlayerScope.read(context);
    if (player.track?.id == station.mediaId) {
      player.toggle();
      return;
    }
    try {
      await playStation(widget.library, player, station);
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.stationPlaybackFailed);
    }
  }

  StationPlayback _playback(
    BroadcastStation station,
    PlayerController player,
  ) => stationPlayback(player, _saved[station.url] ?? station);

  void _favorite(BroadcastStation station) =>
      _edit(() => widget.library.favoriteStation(station));

  Future<void> _options(BroadcastStation station, {bool saved = false}) async {
    final favorited = _saved[station.url]?.favorite ?? false;
    final choice = await showActionSheet<String>(
      context,
      title: station.name,
      rows: [
        (
          'favorite',
          favorited ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          favorited ? context.l10n.unfavorite : context.l10n.favorite,
        ),
        if (saved)
          ('delete', Icons.delete_outline_rounded, context.l10n.removeStation),
      ],
    );
    if (!mounted || choice == null) return;
    choice == 'delete'
        ? _edit(() => widget.library.deleteStation(station.id))
        : _favorite(station);
  }

  Widget _row(
    BroadcastStation station,
    PlayerController player, {
    bool saved = false,
  }) {
    final favorited = _saved[station.url]?.favorite ?? false;
    final busy = _editing || _loadingSaved;
    return StationRow(
      station: station,
      playback: _playback(station, player),
      onTap: () => _play(_saved[station.url] ?? station),
      trailing: saved
          ? StationAction(
              icon: Icons.more_horiz_rounded,
              label: context.l10n.optionsForItem(station.name),
              onTap: busy ? null : () => _options(station, saved: true),
            )
          : StationAction(
              icon: favorited
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: favorited ? const Color(0xFFFF375F) : null,
              label: context.l10n.playerActionFor(
                favorited ? context.l10n.unfavorite : context.l10n.favorite,
                station.name,
              ),
              onTap: busy ? null : () => _favorite(station),
            ),
    );
  }

  Widget _heading(String title, {double top = 30}) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: EdgeInsets.fromLTRB(20, top, 20, 10),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
          color: EchoColors.of(context).fg,
        ),
      ),
    ),
  );

  Widget _featured(PlayerController player) => SizedBox(
    height: StationCard.heightFor(context),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      physics: const SnapScrollPhysics(
        extent: StationCard.width + StationCard.gap,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemCount: recommendedStations.length,
      separatorBuilder: (_, _) => const SizedBox(width: StationCard.gap),
      itemBuilder: (context, i) {
        final station = recommendedStations[i];
        return StationCard(
          station: station,
          playback: _playback(station, player),
          onTap: () => _play(_saved[station.url] ?? station),
          onLongPress: _editing || _loadingSaved
              ? null
              : () => _options(station),
        );
      },
    ),
  );

  /// 打开一个分类或地区的电台列表；回来时刷新收藏。
  Future<void> _browse(RadioCategory category) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            RadioCategoryPage(library: widget.library, category: category),
      ),
    );
    if (mounted) _load();
  }

  /// 发现电台：类型和地区各一组，点一格进入该分类的完整列表。
  Widget _discover() {
    final l10n = context.l10n;
    List<(String, VoidCallback)> cells(List<RadioCategory> categories) => [
      for (final category in categories)
        (category.label(l10n), () => _browse(category)),
    ];
    return BroadcastCategoryGrid(
      groups: [
        (l10n.radioGenres, cells(radioGenreCategories)),
        (l10n.radioRegions, cells(radioRegionCategories)),
      ],
    );
  }

  Widget _searchResults(PlayerController player) => Swap(
    resize: true,
    alignment: Alignment.topCenter,
    child: switch (_results) {
      _ when _searching => Padding(
        key: const ValueKey('searching'),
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
      ),
      _ when _searchFailed => BroadcastFeedback(
        context.l10n.stationDirectoryUnavailable,
        key: const ValueKey('failed'),
        onRetry: () => _searchFor(_query),
      ),
      final results? when results.isEmpty => BroadcastFeedback(
        context.l10n.noMatchingStations,
        key: const ValueKey('empty'),
        icon: Icons.search_rounded,
      ),
      final results? => BroadcastGroup(
        inset: StationRow.textStart,
        key: ValueKey(('results', _query)),
        children: [for (final station in results) _row(station, player)],
      ),
      null => const SizedBox.shrink(key: ValueKey('idle')),
    },
  );

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final dock = MediaQuery.paddingOf(context).bottom;
    _position.restore(
      context,
      '${widget.memoryKey}/${Uri.encodeComponent(_query)}',
      ready: !_searching && !_loadingSaved && !_searchFailed && !_savedFailed,
    );
    return ListView(
      controller: _position.controller,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(0, 4, 0, dock + 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: EchoSearchField(
            controller: _search,
            hint: context.l10n.searchStations,
            onChanged: _changed,
            onSubmitted: (value) {
              if (_delay?.isActive == true || _searchFailed) _searchFor(value);
            },
          ),
        ),
        if (_query.isNotEmpty) ...[
          _heading(context.l10n.searchResults, top: 24),
          _searchResults(player),
        ] else ...[
          Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _savedFailed
                ? BroadcastFeedback(
                    context.l10n.savedStationsError,
                    key: const ValueKey('failed'),
                    onRetry: _load,
                  )
                : const SizedBox(key: ValueKey('ok'), width: double.infinity),
          ),
          AnimatedRows(
            children: [
              if (_saved.isNotEmpty)
                Column(
                  key: const ValueKey('mine'),
                  children: [
                    _heading(context.l10n.myStations, top: 24),
                    BroadcastGroup(
                      inset: StationRow.textStart,
                      children: [
                        for (final station in _saved.values)
                          KeyedSubtree(
                            key: ValueKey(station.url),
                            child: _row(station, player, saved: true),
                          ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
          _heading(context.l10n.radioDiscover, top: _saved.isEmpty ? 24 : 30),
          _discover(),
          _heading(context.l10n.featuredStations, top: 22),
          _featured(player),
          _heading(context.l10n.guangdongStations),
          BroadcastGroup(
            inset: StationRow.textStart,
            children: [
              for (final station in guangzhouStations) _row(station, player),
            ],
          ),
        ],
      ],
    );
  }
}
