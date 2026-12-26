import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/single_pointer_guard.dart';
import '../../l10n/localization.dart';
import 'lyric_line.dart';
import 'lyrics_clock.dart';

/// The sheet may be dismissed before a write completes. Keep the last intent
/// outside its State and serialize native writes, including the final flush.
class TrackLyricsOffset {
  TrackLyricsOffset(this.trackId);

  final String trackId;
  int? initial, value;
  int? _saved;
  Timer? _debounce;
  Future<bool>? _writing;
  bool failed = false;
  bool _closed = false;

  bool get changed => _saved != initial;
  int get delta => (value ?? 0) - (initial ?? 0);

  void load(int offset) {
    if (initial != null || _closed) return;
    initial = _saved = value = offset;
  }

  void adjust(int next, VoidCallback onFailure) {
    if (_closed || value == null) return;
    value = next.clamp(-30000, 30000);
    failed = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      if (!await flush() && !_closed) onFailure();
    });
  }

  Future<bool> flush({bool close = false}) {
    if (close) _closed = true;
    _debounce?.cancel();
    return _writing ??= _save().whenComplete(() => _writing = null);
  }

  Future<bool> _save() async {
    while (_saved != value) {
      final pending = value!;
      try {
        await const LocalLibraryFiles().setLyricsOffset(trackId, pending);
        _saved = pending;
      } on Exception {
        if (value != pending) continue;
        failed = true;
        return false;
      }
    }
    failed = false;
    return true;
  }
}

class LyricsOffsetControls extends StatefulWidget {
  const LyricsOffsetControls({
    super.key,
    required this.offset,
    required this.lines,
    required this.position,
    required this.delay,
    required this.enabled,
    required this.onChanged,
    required this.trackChanged,
    required this.onRetry,
  });

  final TrackLyricsOffset offset;
  final List<LyricLine> lines;
  final Duration? Function() position;
  final Duration delay;
  final bool enabled;
  final bool trackChanged;
  final ValueChanged<int> onChanged;
  final VoidCallback onRetry;

  @override
  State<LyricsOffsetControls> createState() => _LyricsOffsetControlsState();
}

class _LyricsOffsetControlsState extends State<LyricsOffsetControls> {
  late final _clock = LyricsClock(
    lines: widget.lines,
    position: () => widget.position() ?? Duration.zero,
    delay: _delay,
  );
  Duration get _delay =>
      widget.delay + Duration(milliseconds: widget.offset.delta);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncActive();
  }

  void _syncActive() {
    _clock.active =
        !widget.trackChanged &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
  }

  @override
  void didUpdateWidget(LyricsOffsetControls old) {
    super.didUpdateWidget(old);
    _clock.delay = _delay;
    if (old.trackChanged != widget.trackChanged) _syncActive();
    _clock.sync();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = EchoColors.of(context);
    final offset = widget.offset.value!;
    final editable = widget.enabled && !widget.trackChanged;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l.trackLyricsOffset,
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              Text(
                '${offset > 0 ? '+' : ''}$offset ms',
                style: TextStyle(
                  color: colors.fg,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                tooltip: l.reset,
                onPressed: editable && offset != 0
                    ? () => widget.onChanged(0)
                    : null,
                icon: const Icon(Icons.restart_alt_rounded),
              ),
            ],
          ),
          if (widget.trackChanged)
            Text(
              l.lyricsOffsetSongChanged,
              style: TextStyle(fontSize: 14, color: colors.fg2),
            )
          else if (widget.lines.isNotEmpty && !widget.lines.first.at.isNegative)
            ValueListenableBuilder(
              valueListenable: _clock,
              builder: (context, index, _) => Text(
                widget.lines[index].text,
                style: TextStyle(fontSize: 14, color: colors.fg2),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final step in [-100, 100]) ...[
                if (step > 0) const SizedBox(width: 10),
                Expanded(
                  child: _OffsetStep(
                    key: ValueKey((widget.offset, step)),
                    enabled:
                        editable &&
                        (step < 0 ? offset > -30000 : offset < 30000),
                    label: step < 0 ? l.lyricsEarlier : l.lyricsLater,
                    delta: step,
                    onStep: () => widget.onChanged(widget.offset.value! + step),
                  ),
                ),
              ],
            ],
          ),
          if (widget.offset.failed)
            Row(
              children: [
                Expanded(child: Text(l.lyricsOffsetFailed)),
                TextButton(
                  onPressed: widget.enabled ? widget.onRetry : null,
                  child: Text(l.retry),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _OffsetStep extends StatefulWidget {
  const _OffsetStep({
    super.key,
    required this.label,
    required this.delta,
    required this.enabled,
    required this.onStep,
  });
  final String label;
  final int delta;
  final bool enabled;
  final VoidCallback onStep;

  @override
  State<_OffsetStep> createState() => _OffsetStepState();
}

class _OffsetStepState extends State<_OffsetStep> {
  Timer? _timer;
  bool _holding = false;

  void _stop() {
    _holding = false;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didUpdateWidget(_OffsetStep old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.delta < 0 ? '−100 ms' : '+100 ms';
    return SinglePointerGuard(
      onBegin: () => _holding = widget.enabled,
      onAbort: _stop,
      onFinish: _stop,
      child: GestureDetector(
        onLongPressStart: !widget.enabled
            ? null
            : (_) {
                if (!_holding || ModalRoute.isCurrentOf(context) == false) {
                  return;
                }
                widget.onStep();
                _timer = Timer.periodic(const Duration(milliseconds: 125), (_) {
                  if (!mounted ||
                      !widget.enabled ||
                      ModalRoute.isCurrentOf(context) == false) {
                    _stop();
                    return;
                  }
                  widget.onStep();
                });
              },
        onLongPressEnd: (_) => _stop(),
        onLongPressCancel: _stop,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: EchoColors.of(context).fg.withValues(alpha: .055),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          ),
          onPressed: widget.enabled ? widget.onStep : null,
          child: Wrap(
            spacing: 5,
            alignment: WrapAlignment.center,
            children: [Text(widget.label), Text(step)],
          ),
        ),
      ),
    );
  }
}
