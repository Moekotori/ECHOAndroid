import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import 'deck_controller.dart';
import 'duo_protocol.dart';

// The console's palette, plus one colour for warnings.
const _mint = Color(0xff81ecd0);
const _muted = Color(0xffa5b3c5);
const _dim = Color(0xff6f7f91);
const _dark = Color(0xff0c141f);
const _amber = Color(0xffffcc88);
const _line = Color(0xff273443);
const _tile = Color(0xff162331);
const _tileSelected = Color(0xff1c3039);
const _rowHeight = 40.0;
const _tabular = [FontFeature.tabularFigures()];
const _warning = TextStyle(fontSize: 13, color: _amber);

const _icons = <String, IconData>{
  'source': Icons.audio_file_outlined,
  'decode': Icons.memory_rounded,
  'process': Icons.tune_rounded,
  'resample': Icons.waves_rounded,
  'link': Icons.wifi_tethering_rounded,
  'output': Icons.speaker_rounded,
};

/// What the chip shows for an output: name, mode, and the format native
/// reported, if it reported one. A missing format stays missing.
String deckOutputText(DeckOutput? output, AppLocalizations l10n) {
  if (output == null) return '';
  if (!output.usb) return l10n.systemOutput;
  return [
    output.device,
    output.mode,
    output.format,
  ].whereType<String>().join(' · ');
}

/// How the chip shares its width, after the icon, between the device name
/// and the `mode · format` tail. Both keep their size when they fit.
/// Otherwise the name is cut, but not below 96 and never so far that the
/// tail has to drop below 70% of its own size. Past that the tail shrinks
/// and the name is cut further. The tail is scaled, never truncated.
({double name, double tail}) deckChipSplit({
  required double room,
  required double name,
  required double tail,
  double gap = 6,
}) {
  // A chip narrower than its icon has no room to share.
  room = math.max(room, 0.0);
  if (tail == 0) return (name: math.min(name, room), tail: 0);
  const keep = 96.0;
  final least = math.min(tail, room) * 0.7;
  final cut = math.max(math.min(keep, room - gap - least), room - gap - tail);
  final width = math.min(name, math.max(cut, 0.0));
  return (name: width, tail: math.max(room - gap - width, 0.0));
}

/// Same meaning as on the single screen: mint is untouched, white is
/// altered, grey is unknown.
Color _ink(String integrity) => switch (integrity) {
  'intact' => _mint,
  'altered' => Colors.white,
  _ => _muted,
};

/// Read-only output information. It covers the queue while open; the top
/// bar and the transport bar stay visible around it.
class DuoOutputPanel extends StatefulWidget {
  const DuoOutputPanel({super.key, required this.deck});

  final DeckController deck;

  @override
  State<DuoOutputPanel> createState() => _DuoOutputPanelState();
}

class _DuoOutputPanelState extends State<DuoOutputPanel> {
  final _blocks = <int, GlobalKey>{};
  // The switch has a key of its own rather than one more entry in [_blocks]:
  // when the stage count changes, an index is a stage one second and the
  // switch the next, and a key must not change hands between widget types.
  final _switch = GlobalKey();
  final _viewport = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Answers replace the rows every second, so the selection has to be
    // checked after every layout, not only when it moves.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    return ColoredBox(
      key: const ValueKey('duo-output-panel'),
      color: _dark,
      child: Column(
        children: [
          _tabs(l10n),
          Expanded(
            child: switch (widget.deck.page) {
              DeckPage.signalPath => _signal(l10n),
              DeckPage.usbDiagnostics => _diagnostics(l10n),
            },
          ),
        ],
      ),
    );
  }

  Widget _tabs(AppLocalizations l10n) {
    final deck = widget.deck;
    return Padding(
      // The close button is 48 high on its own: Material's tap target.
      padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
      child: Row(
        children: [
          for (final page in DeckPage.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _Tab(
                key: ValueKey('duo-panel-tab-${page.name}'),
                label: switch (page) {
                  DeckPage.signalPath => l10n.signalPath,
                  DeckPage.usbDiagnostics => l10n.usbDiagnostics,
                },
                selected: deck.page == page,
                onTap: () => deck.showPage(page),
              ),
            ),
          const Spacer(),
          IconButton(
            key: const ValueKey('duo-panel-close'),
            tooltip: l10n.duoPanelClose,
            iconSize: 20,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            onPressed: deck.closePanel,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _signal(AppLocalizations l10n) {
    final deck = widget.deck;
    final path = deck.path;
    if (path == null) {
      final failed = deck.read == DeckRead.failed;
      return _blank(l10n, switch (deck.read) {
        DeckRead.failed => l10n.duoReadFailed,
        DeckRead.loading => l10n.loading,
        DeckRead.ready => l10n.notPlaying,
      }, warning: failed);
    }
    return Column(
      children: [
        _Endpoints(path: path),
        Expanded(
          child: SingleChildScrollView(
            key: _viewport,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
            child: Column(
              children: [
                for (var index = 0; index < path.stages.length; index++)
                  _StageBlock(
                    key: _blocks.putIfAbsent(index, GlobalKey.new),
                    index: index,
                    stage: path.stages[index],
                    selected: deck.panelRow == index,
                    expanded: deck.expanded.contains(path.stages[index].kind),
                    onTap: () => deck.selectStage(index, toggle: true),
                  ),
                // The switch is a row of this page only while there is a
                // path: with nothing playing the page is a blank message.
                _SwitchBlock(
                  key: _switch,
                  selected: deck.onSwitch,
                  value: deck.output?.exclusive ?? false,
                  pending: deck.exclusivePending,
                  // Until the engine has said where audio goes, the state of
                  // the switch is a guess, so it does not act.
                  enabled: deck.output != null,
                  onTap: () => deck.selectStage(path.stages.length),
                ),
              ],
            ),
          ),
        ),
        // The last good answer stays on screen; only its age is announced.
        if (deck.read == DeckRead.failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: Text(l10n.duoReadFailed, style: _warning),
          ),
      ],
    );
  }

  /// USB diagnostics arrive with M2. Until then the page holds the summary.
  Widget _diagnostics(AppLocalizations l10n) {
    final summary = deckOutputText(widget.deck.output, l10n);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.usb_rounded, size: 34, color: _muted),
          const SizedBox(height: 10),
          if (summary.isNotEmpty) ...[
            Text(
              summary,
              style: const TextStyle(fontSize: 15, color: Colors.white),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            l10n.duoUsbPending,
            style: const TextStyle(fontSize: 13, color: _muted),
          ),
        ],
      ),
    );
  }

  /// No path to show. The output itself is still worth reading.
  Widget _blank(AppLocalizations l10n, String message, {bool warning = false}) {
    final summary = deckOutputText(widget.deck.output, l10n);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (summary.isNotEmpty) ...[
            Text(summary, style: const TextStyle(fontSize: 15, color: _muted)),
            const SizedBox(height: 8),
          ],
          Text(
            message,
            style: warning
                ? _warning
                : const TextStyle(fontSize: 16, color: Colors.white),
          ),
        ],
      ),
    );
  }

  /// Scrolls just enough to bring the selected row, with its details, back
  /// into view.
  void _reveal() {
    final deck = widget.deck;
    final context =
        (deck.onSwitch ? _switch : _blocks[deck.panelRow])?.currentContext;
    final scroll = context == null ? null : Scrollable.maybeOf(context);
    final block = context?.findRenderObject();
    final viewport = _viewport.currentContext?.findRenderObject();
    if (scroll == null ||
        block is! RenderBox ||
        viewport is! RenderBox ||
        !block.hasSize) {
      return;
    }
    final top = block.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final height = viewport.size.height;
    final double jump;
    if (top < 0) {
      jump = top;
    } else if (block.size.height <= height &&
        top + block.size.height > height) {
      jump = top + block.size.height - height;
    } else {
      return;
    }
    final position = scroll.position;
    position.jumpTo(
      (position.pixels + jump).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? _mint : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? _mint : _line),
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
                color: selected ? _dark : _muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The file format against what the output reports, with the verdict.
class _Endpoints extends StatelessWidget {
  const _Endpoints({required this.path});

  final DeckSignalPath path;

  @override
  Widget build(BuildContext context) {
    final ink = _ink(path.integrity);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: Row(
        children: [
          Expanded(child: _End(end: path.source, alignEnd: false)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LimitedBox(
                  maxWidth: 120,
                  child: Text(
                    path.verdict,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: path.integrity == 'intact' ? ink : Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Icon(Icons.arrow_forward_rounded, size: 18, color: ink),
              ],
            ),
          ),
          Expanded(child: _End(end: path.output, alignEnd: true)),
        ],
      ),
    );
  }
}

class _End extends StatelessWidget {
  const _End({required this.end, required this.alignEnd});

  final DeckSignalEnd end;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          end.value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: end.value == '—' ? _muted : Colors.white,
            fontFeatures: _tabular,
          ),
        ),
        Text(
          end.detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: alignEnd ? TextAlign.end : TextAlign.start,
          style: const TextStyle(fontSize: 11.5, color: _muted),
        ),
      ],
    );
  }
}

/// One stage of the path, and its details when expanded.
class _StageBlock extends StatelessWidget {
  const _StageBlock({
    super.key,
    required this.index,
    required this.stage,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });

  final int index;
  final DeckSignalStage stage;
  final bool selected, expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dim = stage.mark == 'bypassed';
    final ink = _ink(stage.integrity);
    final text = TextStyle(color: dim ? _dim : Colors.white);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        key: ValueKey('duo-panel-stage-$index'),
        button: true,
        selected: selected,
        child: Material(
          color: selected ? _tileSelected : _tile,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? _mint : _line,
              width: selected ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _rowHeight,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: Center(
                          child: _Dot(
                            color: dim ? _dim : ink,
                            hollow: stage.mark == 'changes',
                          ),
                        ),
                      ),
                      Icon(
                        _icons[stage.kind] ??
                            Icons.settings_input_component_rounded,
                        size: 18,
                        color: dim ? _dim : ink,
                      ),
                      const SizedBox(width: 8),
                      LimitedBox(
                        maxWidth: 118,
                        child: Text(
                          stage.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: text.color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          stage.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: dim ? _dim : _muted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (stage.format.isNotEmpty)
                        LimitedBox(
                          maxWidth: 150,
                          child: Text(
                            stage.format,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: text.color,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                      if (stage.facts.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Icon(
                          expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 18,
                          color: _muted,
                        ),
                      ],
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
                if (expanded)
                  for (final fact in stage.facts)
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 52,
                        right: 14,
                        bottom: 5,
                      ),
                      child: Row(
                        children: [
                          Flexible(
                            flex: 2,
                            child: Text(
                              fact.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: fact.muted ? _dim : _muted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            flex: 3,
                            child: Text(
                              fact.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: fact.muted ? _dim : Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The USB exclusive switch, the last row of the signal path. The whole row
/// flips it, and so does the switch itself, by tap or by drag.
class _SwitchBlock extends StatelessWidget {
  const _SwitchBlock({
    super.key,
    required this.selected,
    required this.value,
    required this.pending,
    required this.enabled,
    required this.onTap,
  });

  final bool selected, value, enabled;

  /// What the switch shows while a change is out: the state it is waiting
  /// for. Another flip is refused until then, by the controller.
  final bool? pending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        key: ValueKey('duo-panel-exclusive'),
        button: true,
        selected: selected,
        child: Material(
          color: selected ? _tileSelected : _tile,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? _mint : _line,
              width: selected ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: SizedBox(
              height: _rowHeight,
              child: Row(
                children: [
                  // The icon sits where the icons of the stages do.
                  const SizedBox(width: 26),
                  Icon(
                    Icons.usb_rounded,
                    size: 18,
                    color: enabled ? _mint : _dim,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.usbExclusive,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: enabled ? Colors.white : _dim,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // As high as the row, so it does not pad itself to 48.
                  Switch(
                    value: pending ?? value,
                    onChanged: enabled ? (_) => onTap() : null,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Filled where the signal leaves a stage untouched, hollow where it changed.
class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.hollow});

  final Color color;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hollow ? Colors.transparent : color,
        border: hollow ? Border.all(color: color, width: 1.5) : null,
      ),
    );
  }
}
