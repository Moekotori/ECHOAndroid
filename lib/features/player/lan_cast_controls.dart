import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/glass.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../connect/hub/cast_outputs.dart';
import '../library/track.dart';

/// 播放页和互联页共用的局域网投送控制。
class LanCastControls extends StatefulWidget {
  const LanCastControls({super.key, required this.cast, required this.session});

  final CastOutputs cast;
  final LanCastSession session;

  @override
  State<LanCastControls> createState() => _LanCastControlsState();
}

class _LanCastControlsState extends State<LanCastControls> {
  double? _seek;
  double? _volume;
  Timer? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateClock();
  }

  @override
  void didUpdateWidget(LanCastControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.index != widget.session.index) _seek = null;
    _updateClock();
  }

  void _updateClock() {
    if (TickerMode.valuesOf(context).enabled &&
        widget.session.playing &&
        widget.session.renderer.kind == 'chromecast') {
      _clock ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = widget.session;
    final cast = widget.cast;
    final position = _seek ?? s.positionAt(DateTime.now()).toDouble();
    final volume = _volume ?? s.volume;
    final artist = s.artist;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      radius: 24,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (cast.nowPlaying case final track?) ...[
                SizedBox.square(dimension: 60, child: CoverImage(track.cover)),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.castNowOn(s.renderer.name),
                      style: TextStyle(color: c.fg2),
                    ),
                    Text(
                      s.title?.isNotEmpty == true
                          ? s.title!
                          : l10n.unknownTrack,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.fg,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (artist != null && artist.isNotEmpty)
                      Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.fg2),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (s.durationMs > 0) ...[
            Slider(
              value: position.clamp(0, s.durationMs.toDouble()),
              max: s.durationMs.toDouble(),
              semanticFormatterCallback: (value) =>
                  formatDuration(Duration(milliseconds: value.round())),
              onChanged: (value) => setState(() => _seek = value),
              onChangeEnd: (value) {
                if (_seek == null) return;
                setState(() => _seek = null);
                cast.seek(value.round());
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatDuration(Duration(milliseconds: position.round())),
                  style: TextStyle(color: c.fg2),
                ),
                Text(
                  formatDuration(Duration(milliseconds: s.durationMs)),
                  style: TextStyle(color: c.fg2),
                ),
              ],
            ),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: l10n.previousTrack,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: s.canPrevious ? () => cast.skip(-1) : null,
              ),
              IconButton.filled(
                tooltip: s.playing ? l10n.pause : l10n.play,
                icon: SwapIcon(
                  s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
                onPressed: cast.toggle,
              ),
              IconButton(
                tooltip: l10n.nextTrack,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: s.canNext ? () => cast.skip(1) : null,
              ),
            ],
          ),
          if (volume != null)
            Row(
              children: [
                Icon(Icons.volume_down_rounded, size: 18, color: c.fg3),
                Expanded(
                  child: Semantics(
                    label: l10n.volume,
                    child: Slider(
                      value: volume.clamp(0, 1),
                      onChanged: (value) => setState(() => _volume = value),
                      onChangeEnd: (value) {
                        setState(() => _volume = null);
                        cast.setVolume(value);
                      },
                    ),
                  ),
                ),
                Icon(Icons.volume_up_rounded, size: 18, color: c.fg3),
              ],
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => unawaited(cast.stop()),
              icon: const Icon(Icons.stop_rounded),
              label: Text(l10n.castStop),
            ),
          ),
        ],
      ),
    );
  }
}
