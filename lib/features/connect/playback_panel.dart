import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/commit_slider.dart';
import '../../design/swap.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../../design/glass.dart';
import 'remote_controller.dart';

String _time(int ms) =>
    '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';

/// 电脑正在播放：曲目、进度、走带控制，[actions] 放队列、顺序、倍速等次要操作。
class PlaybackPanel extends StatefulWidget {
  const PlaybackPanel({
    super.key,
    required this.state,
    required this.onToggle,
    required this.onSeek,
    this.onPrevious,
    this.onNext,
    this.onStop,
    this.progress,
    this.actions = const [],
  });
  final RemotePlayback state;
  final VoidCallback? onToggle;
  final ValueChanged<int>? onSeek;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onStop;
  final ValueGetter<double>? progress;
  final List<Widget> actions;
  @override
  State<PlaybackPanel> createState() => _PlaybackPanelState();
}

class _PlaybackPanelState extends State<PlaybackPanel> with VisualTicks {
  double? _drag;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(PlaybackPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.playbackKey != widget.state.playbackKey ||
        widget.onSeek == null) {
      _drag = null;
    }
    _syncTicker();
  }

  void _syncTicker() {
    visualRate = widget.state.playing && widget.progress != null
        ? VisualRate.seconds
        : null;
  }

  @override
  void onVisualTick(Duration delta) {
    if (_drag == null) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final l10n = context.l10n;
    final max = s.durationMs > 0 ? s.durationMs.toDouble() : 1.0;
    final progress = widget.progress?.call();
    final position =
        (_drag ?? (progress == null ? s.positionMs : progress * max))
            .clamp(0.0, max)
            .toDouble();
    final c = EchoColors.of(context);
    final timeStyle = TextStyle(
      fontSize: 12,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return DefaultTextStyle(
      style: TextStyle(color: c.fg, fontSize: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.laptop_rounded, size: 15, color: c.fg3),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.device,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: c.fg3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            s.title.isEmpty ? l10n.nothingPlaying : s.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              height: 1.25,
              letterSpacing: -.3,
            ),
          ),
          if (s.artist.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.pcArtist(s.artist),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: c.fg2),
              ),
            ),
          const SizedBox(height: 22),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              padding: EdgeInsets.zero,
              trackHeight: 3,
              activeTrackColor: c.fg,
              inactiveTrackColor: c.hair,
              disabledActiveTrackColor: c.fg3,
              disabledInactiveTrackColor: c.hair,
              thumbColor: c.fg,
              disabledThumbColor: c.fg3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              overlayColor: c.fg.withValues(alpha: .08),
            ),
            child: SizedBox(
              height: 24,
              child: CommitSlider(
                target: s.playbackKey,
                value: position,
                max: max,
                semanticFormatterCallback: (v) => _time(v.round()),
                onPreview: (v) => setState(() => _drag = v),
                onCancel: () => setState(() => _drag = null),
                onCommit: widget.onSeek == null || s.durationMs <= 0
                    ? null
                    : (v) {
                        setState(() => _drag = null);
                        widget.onSeek?.call(v.round());
                      },
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_time(position.round()), style: timeStyle),
              Text(_time(s.durationMs), style: timeStyle),
            ],
          ),
          const SizedBox(height: 10),
          IconTheme.merge(
            data: IconThemeData(color: c.fg),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: widget.onPrevious,
                  tooltip: l10n.previousTrack,
                  iconSize: 30,
                  icon: const Icon(Icons.skip_previous_rounded),
                ),
                const SizedBox(width: 20),
                // 液态玻璃下播放键是一颗玻璃珠，关闭时仍是淡色圆底。
                GlassCard(
                  radius: 30,
                  width: 60,
                  height: 60,
                  color: const Color(0x00000000),
                  glassColor: c.surfaceHigh,
                  child: IconButton(
                    onPressed: widget.onToggle,
                    tooltip: s.playing ? l10n.pause : l10n.play,
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(60),
                      backgroundColor: c.fg.withValues(alpha: .08),
                    ),
                    icon: SwapIcon(
                      s.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 34,
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                IconButton(
                  onPressed: widget.onNext,
                  tooltip: l10n.nextTrack,
                  iconSize: 30,
                  icon: const Icon(Icons.skip_next_rounded),
                ),
              ],
            ),
          ),
          if (widget.actions.isNotEmpty || widget.onStop != null) ...[
            const SizedBox(height: 6),
            IconTheme.merge(
              data: IconThemeData(color: c.fg2, size: 22),
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 13, color: c.fg2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ...widget.actions,
                    if (widget.onStop != null)
                      IconButton(
                        onPressed: widget.onStop,
                        tooltip: l10n.linkStopPlayback,
                        icon: const Icon(Icons.stop_rounded),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
