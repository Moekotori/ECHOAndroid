import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/commit_slider.dart';
import '../../design/theme.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import 'deck_controller.dart';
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
                  Text(
                    l10n.playQueue,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      count == null ? '' : l10n.trackCount(count),
                      style: const TextStyle(color: _muted),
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
            Expanded(child: _queue(l10n)),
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
                    null => l10n.duoControls,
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
            Text(
              l10n.duoChooseSong,
              style: const TextStyle(color: _muted, fontSize: 15),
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
                final selected = index == _deck.selected;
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
        return ColoredBox(
          color: const Color(0xff162331),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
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
                  onPressed: deck.hasTrack
                      ? () => deck.transport('toggle')
                      : null,
                ),
                IconButton(
                  tooltip: context.l10n.nextTrack,
                  iconSize: 30,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: deck.hasTrack && anchor!.hasNext
                      ? () => deck.transport('next')
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ValueListenableBuilder<int>(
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
                              target: (
                                deck,
                                anchor?.revision,
                                anchor?.current,
                                duration,
                              ),
                              value: position.toDouble(),
                              max: limit.toDouble(),
                              activeColor: _mint,
                              onStart: (value) => deck.beginDrag(value.round()),
                              onPreview: (value) => deck.drag(value.round()),
                              onCancel: () {
                                if (deck.scrub != null) deck.cancel();
                              },
                              onCommit: deck.seekable
                                  ? (_) => deck.commitDrag()
                                  : null,
                            ),
                          ),
                          Text(_time(duration), style: text),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        );
      },
    );
  }
}
