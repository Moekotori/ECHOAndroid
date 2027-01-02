import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/commit_slider.dart';
import '../../design/theme.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../player/play_mode_sheet.dart';
import '../player/player_controller.dart';
import 'deck_controller.dart';
import 'deck_library.dart';
import 'duo_library.dart';
import 'duo_output_panel.dart';
import 'duo_protocol.dart';

const _mint = Color(0xff81ecd0);
const _muted = Color(0xffa5b3c5);
const _dark = Color(0xff0c141f);
const _rowHeight = 52.0;

String _time(int ms) {
  final seconds = ms.clamp(0, 1 << 48) ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Runs on engine B without PlayerScope, platform plugins or a second player.
class DuoConsole extends StatefulWidget {
  const DuoConsole({super.key});

  @override
  State<DuoConsole> createState() => _DuoConsoleState();
}

class _DuoConsoleState extends State<DuoConsole> {
  final _deck = DeckController();
  late final _scroll = ScrollController(onAttach: (_) => _scheduleReveal());
  int _handledReveal = -1;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _deck.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_deck.connect());
    });
  }

  void _changed() {
    setState(() {});
    _scheduleReveal();
  }

  // Queue and playback messages can arrive in different frames, in either order.
  // Coalesce them and read the latest selection only after the list has laid out.
  void _scheduleReveal() {
    if (_scheduled || _handledReveal == _deck.reveal) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_deck.synced || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (!position.hasContentDimensions || position.viewportDimension <= 0) {
        return;
      }
      final selected = _deck.selected;
      if (selected < 0 || selected >= _deck.queue!.tracks.length) return;
      final start = selected * _rowHeight;
      final height = position.viewportDimension;
      if (start < position.pixels ||
          start + _rowHeight > position.pixels + height) {
        // A synchronous reveal cannot finish out of order after a quick reversal.
        final target = (start - (height - _rowHeight) / 2).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        _scroll.jumpTo(target);
      }
      _handledReveal = _deck.reveal;
    });
  }

  @override
  void dispose() {
    _deck.removeListener(_changed);
    _deck.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: appLocale(_deck.localeTag),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: systemFontFamily,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _mint,
          brightness: Brightness.dark,
        ).copyWith(primary: _mint),
      ),
      home: Builder(builder: _body),
    );
  }

  Widget _body(BuildContext context) {
    final count = _deck.queue?.tracks.length;
    final l10n = context.l10n;
    return Scaffold(
      backgroundColor: _dark,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 5, 12, 5),
              child: Row(
                children: [
                  const Icon(Icons.queue_music_rounded, color: _mint, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    // The tabs and the count shrink as a whole when the bar
                    // is too narrow for them. The chip takes what is left.
                    child: Row(
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Row(
                              children: [
                                _headerTabs(l10n),
                                const SizedBox(width: 10),
                                Text(
                                  count == null ? '' : l10n.trackCount(count),
                                  style: const TextStyle(color: _muted),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: _OutputChip(deck: _deck)),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _deck.exit,
                    icon: const Icon(Icons.close_rounded, size: 19),
                    label: Text(l10n.duoExit),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xff273443)),
            // The panel and the library cover the queue rather than
            // replacing it, so the list and its scroll position are exactly
            // as they were underneath either.
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _queue(l10n)),
                  if (_deck.libraryOpen && !_deck.panelOpen)
                    Positioned.fill(child: DuoLibrary(deck: _deck)),
                  if (_deck.panelOpen)
                    Positioned.fill(child: DuoOutputPanel(deck: _deck)),
                ],
              ),
            ),
            _Transport(deck: _deck),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 5, 14, 9),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  switch (_deck.notice) {
                    DeckNotice.toggleTimeout => l10n.duoToggleTimeout,
                    DeckNotice.queueChanged => l10n.duoQueueChanged,
                    DeckNotice.actionFailed => l10n.duoActionFailed,
                    DeckNotice.timeout => l10n.duoTimeout,
                    DeckNotice.libraryChanged => l10n.duoLibraryChanged,
                    // The keys mean something else wherever the selection is.
                    null => switch (_deck.focus) {
                      DeckFocus.panel =>
                        _deck.onSwitch
                            ? l10n.duoPanelSwitchControls
                            : l10n.duoPanelControls,
                      DeckFocus.top => switch (_deck.top) {
                        DeckTop.queue => l10n.duoTopQueueControls,
                        DeckTop.albums => l10n.duoTopAlbumsControls,
                        DeckTop.output => l10n.duoChipControls,
                      },
                      DeckFocus.library =>
                        _deck.library.level == DeckLibraryLevel.album
                            ? l10n.duoLibraryControls
                            : l10n.duoLibraryAlbumControls,
                      DeckFocus.queue => l10n.duoControls,
                    },
                  },
                  style: TextStyle(
                    fontSize: 13,
                    color: _deck.notice == null
                        ? _muted
                        : const Color(0xffffcc88),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The two top-bar tabs where the title used to be. The queue tab is the
  /// page when the album page is closed; open, the albums tab is. A frame
  /// marks the button that holds the keys; the page itself is not marked,
  /// because the queue and the album grid do not look alike.
  Widget _headerTabs(AppLocalizations l10n) {
    final deck = _deck;
    Widget tab(int index, String label, String name) {
      final focused =
          deck.focus == DeckFocus.top &&
          (index == 0 ? deck.top == DeckTop.queue : deck.top == DeckTop.albums);
      return _HeaderTab(
        key: ValueKey('duo-lib-tab-$name'),
        label: label,
        focused: focused,
        onTap: () => deck.showTab(index),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        tab(0, l10n.playQueue, 'queue'),
        const SizedBox(width: 6),
        tab(1, l10n.albums, 'albums'),
      ],
    );
  }

  Widget _queue(AppLocalizations l10n) {
    final queue = _deck.queue;
    if (_deck.failed) {
      return Center(
        child: TextButton.icon(
          onPressed: _deck.retry,
          icon: const Icon(Icons.refresh),
          label: Text(l10n.duoQueueFailed),
        ),
      );
    }
    if (queue == null) {
      return const Center(child: CircularProgressIndicator(color: _mint));
    }
    if (queue.tracks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.library_music_outlined, size: 46, color: _muted),
            const SizedBox(height: 16),
            Text(
              l10n.duoEmpty,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            // The way in, by touch or by A: the library replaces the queue
            // until a pick has filled it.
            TextButton.icon(
              onPressed: _deck.connected ? _deck.openLibrary : null,
              icon: const Icon(Icons.library_music_rounded, size: 20),
              label: Text(l10n.duoChooseSong),
            ),
          ],
        ),
      );
    }

    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _scheduleReveal();
        return false;
      },
      child: Stack(
        key: const ValueKey('duo-queue-stack'),
        children: [
          Scrollbar(
            key: const ValueKey('duo-queue-scrollbar'),
            controller: _scroll,
            child: ListView.builder(
              key: const ValueKey('duo-queue-list'),
              controller: _scroll,
              itemExtent: _rowHeight,
              padding: EdgeInsets.zero,
              itemCount: queue.tracks.length,
              itemBuilder: (context, index) {
                final row = queue.tracks[index];
                final current = index == queue.current;
                // One selection at a time: while the chip has the focus the
                // row keeps its place, but not its frame.
                final selected =
                    index == _deck.selected && _deck.focus == DeckFocus.queue;
                final playing = _deck.effectivePlaying;
                final color = current ? _mint : Colors.white;
                return Semantics(
                  key: ValueKey('duo-queue-row-$index'),
                  selected: selected,
                  button: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    child: Material(
                      color: selected
                          ? const Color(0xff1c3039)
                          : Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: selected ? _mint : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _deck.synced ? () => _deck.play(index) : null,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 48,
                              child: Center(
                                child: current
                                    ? Icon(
                                        playing
                                            ? Icons.equalizer_rounded
                                            : Icons.pause_rounded,
                                        color: _mint,
                                        size: 21,
                                        semanticLabel: l10n.currentPlayback,
                                      )
                                    : Text(
                                        '${index + 1}',
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 13,
                                        ),
                                      ),
                              ),
                            ),
                            Expanded(
                              flex: 5,
                              child: Text(
                                row.title.isEmpty
                                    ? l10n.unknownTrack
                                    : row.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: color,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: Text(
                                row.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 74,
                              child: Text(
                                row.durationMs > 0
                                    ? _time(row.durationMs)
                                    : '—',
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (!_deck.synced)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: const Color(0x660c141f),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xff263744),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 5,
                          ),
                          child: Text(
                            l10n.duoSyncing,
                            style: const TextStyle(color: _muted, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const _chipName = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: Colors.white,
);
const _chipTail = TextStyle(fontSize: 13, color: _muted);
const _chipFormat = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: Colors.white,
);

/// A top bar tab: the albums entry point and the way back to the queue.
/// Framed while it has the keys. It is never filled to show which page is
/// open; the two pages tell themselves apart.
class _HeaderTab extends StatelessWidget {
  const _HeaderTab({
    super.key,
    required this.label,
    required this.focused,
    required this.onTap,
  });

  final String label;
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: focused,
      child: Material(
        color: focused ? const Color(0xff1c3039) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: focused ? _mint : const Color(0xff273443),
            width: focused ? 2.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: focused ? _mint : _muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The output summary in the top bar. Its box never changes size, so the bar
/// does not move when the summary arrives or changes. Inside, the device
/// name is cut before the mode and the format ever are; see [deckChipSplit].
class _OutputChip extends StatelessWidget {
  const _OutputChip({required this.deck});

  final DeckController deck;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final output = deck.output;
    final usb = output != null && output.usb;
    final focused = deck.focus == DeckFocus.top && deck.top == DeckTop.output;
    final summary = deckOutputText(output, l10n);
    final device = output == null
        ? l10n.outputDevice
        : usb
        ? output.device
        : summary;
    final tail = <(String, TextStyle)>[
      if (output != null && output.usb) ...[
        if (output.mode.isNotEmpty) ...[
          (' · ', _chipTail),
          (output.mode, _chipTail),
        ],
        if (output.format case final reported?) ...[
          (' · ', _chipTail),
          (reported, _chipFormat),
        ],
      ],
    ];
    return Semantics(
      key: const ValueKey('duo-output-chip'),
      button: true,
      selected: focused,
      excludeSemantics: true,
      label: summary.isEmpty ? l10n.outputDevice : summary,
      child: SizedBox(
        height: 34,
        child: Material(
          color: focused ? const Color(0xff1c3039) : const Color(0xff162331),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: focused ? _mint : const Color(0xff273443),
              width: focused ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: deck.connected ? deck.togglePanel : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // What each part would take, so the chip is shared out
                  // before either is laid out.
                  final ambient = DefaultTextStyle.of(context).style;
                  double natural((String, TextStyle) part) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: part.$1,
                        style: ambient.merge(part.$2),
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                    )..layout();
                    final width = painter.width;
                    painter.dispose();
                    return width;
                  }

                  final split = deckChipSplit(
                    room: constraints.maxWidth - 22,
                    name: natural((device, _chipName)),
                    tail: tail.fold(0.0, (sum, part) => sum + natural(part)),
                  );
                  // A chip narrower than its own icon, which only a wide
                  // language on a short bar can produce, shrinks as a whole.
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Row(
                      children: [
                        Icon(
                          output == null
                              ? Icons.settings_input_component_rounded
                              : usb
                              ? Icons.usb_rounded
                              : Icons.speaker_rounded,
                          size: 16,
                          color: focused ? _mint : _muted,
                        ),
                        const SizedBox(width: 6),
                        LimitedBox(
                          maxWidth: split.name,
                          child: Text(
                            device,
                            key: usb
                                ? const ValueKey('duo-output-device')
                                : null,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _chipName,
                          ),
                        ),
                        if (tail.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          LimitedBox(
                            maxWidth: split.tail,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final (text, style) in tail)
                                    Text(
                                      text,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: style,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Transport extends StatefulWidget {
  const _Transport({required this.deck});
  final DeckController deck;
  @override
  State<_Transport> createState() => _TransportState();
}

class _TransportState extends State<_Transport> with VisualTicks {
  final _position = ValueNotifier(0);

  @override
  void onVisualTick(Duration delta) {
    _position.value = widget.deck.anchor.value?.position ?? 0;
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deck = widget.deck;
    return ValueListenableBuilder<DeckAnchor?>(
      valueListenable: deck.anchor,
      builder: (context, anchor, _) {
        final playing = deck.effectivePlaying;
        final duration = anchor?.duration ?? 0;
        visualRate =
            anchor != null &&
                anchor.moving &&
                duration > 0 &&
                deck.scrub == null
            ? VisualRate.forTrack(
                Duration(milliseconds: duration),
                anchor.speed,
              )
            : null;
        _position.value = deck.scrub ?? anchor?.position ?? 0;
        final controls = <Widget>[
          IconButton(
            key: const ValueKey('duo-transport-mode'),
            tooltip: context.l10n.playModeSemantics(
              (anchor?.playMode ?? PlayMode.loopAll).localizedLabel(
                context.l10n,
              ),
            ),
            iconSize: 28,
            // Explicit dimming: the transport bar's default icon colour
            // does not change for a disabled IconButton in this theme.
            icon: Icon(
              playModeIcon(anchor?.playMode ?? PlayMode.loopAll),
              color: deck.canCycleMode ? null : _muted.withValues(alpha: 0.3),
            ),
            onPressed: deck.canCycleMode ? deck.cycleMode : null,
          ),
          IconButton(
            tooltip: context.l10n.previousTrack,
            iconSize: 30,
            icon: const Icon(Icons.skip_previous_rounded),
            onPressed: deck.hasTrack && anchor!.hasPrevious
                ? () => deck.transport('previous')
                : null,
          ),
          IconButton.filled(
            tooltip: playing ? context.l10n.pause : context.l10n.play,
            iconSize: 30,
            style: IconButton.styleFrom(
              backgroundColor: _mint,
              foregroundColor: _dark,
            ),
            icon: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
            onPressed: deck.hasTrack ? () => deck.transport('toggle') : null,
          ),
          IconButton(
            tooltip: context.l10n.nextTrack,
            iconSize: 30,
            icon: const Icon(Icons.skip_next_rounded),
            onPressed: deck.hasTrack && anchor!.hasNext
                ? () => deck.transport('next')
                : null,
          ),
        ];
        final timeline = ValueListenableBuilder<int>(
          valueListenable: _position,
          builder: (context, ms, _) {
            final limit = duration > 0 ? duration : 1;
            final position = ms.clamp(0, limit);
            const text = TextStyle(fontSize: 13, color: _muted);
            return Row(
              children: [
                Text(_time(position), style: text),
                Expanded(
                  child: CommitSlider(
                    target: (deck, anchor?.revision, anchor?.current, duration),
                    value: position.toDouble(),
                    max: limit.toDouble(),
                    activeColor: _mint,
                    onStart: (value) => deck.beginDrag(value.round()),
                    onPreview: (value) => deck.drag(value.round()),
                    onCancel: () {
                      if (deck.scrub != null) deck.cancel();
                    },
                    onCommit: deck.seekable ? (_) => deck.commitDrag() : null,
                  ),
                ),
                Text(_time(duration), style: text),
              ],
            );
          },
        );
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        return ColoredBox(
          color: const Color(0xff162331),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Keep full-sized buttons and a usable seek bar on smaller displays.
                final width = constraints.maxWidth;
                final stacked =
                    width <
                    (deck.lyricsStatic ? 440 + 160 * scale : 280 + 80 * scale);
                final buttons = Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ...controls,
                    if (!stacked) ...[
                      const SizedBox(width: 8),
                      Expanded(child: timeline),
                    ],
                    if (deck.lyricsStatic) ...[
                      const SizedBox(width: 6),
                      _LyricPager(
                        deck: deck,
                        showLabel: !stacked || width >= 310 + 140 * scale,
                      ),
                    ],
                  ],
                );
                return stacked
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [buttons, timeline],
                      )
                    : buttons;
              },
            ),
          ),
        );
      },
    );
  }
}

/// 替上屏翻静态歌词的两个键；上屏自己不收输入，翻页只能从这里发。
class _LyricPager extends StatelessWidget {
  const _LyricPager({required this.deck, required this.showLabel});
  final bool showLabel;

  final DeckController deck;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showLabel)
          Text(
            l10n.duoUpperLyrics,
            style: const TextStyle(fontSize: 13, color: _muted),
          ),
        IconButton(
          tooltip: l10n.duoLyricsPageUp,
          iconSize: 30,
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
          onPressed: () => deck.pageLyrics(-1),
        ),
        IconButton(
          tooltip: l10n.duoLyricsPageDown,
          iconSize: 30,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: () => deck.pageLyrics(1),
        ),
      ],
    );
  }
}
