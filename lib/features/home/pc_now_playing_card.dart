import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/motion.dart';
import '../../design/page_activity.dart';
import '../../design/pressable.dart';
import '../../design/visual_ticks.dart';
import '../library/track.dart';
import '../../l10n/localization.dart';

/// 与首页其他分区对齐的电脑播放状态与操作。
class PcNowPlayingCard extends StatelessWidget {
  const PcNowPlayingCard({
    super.key,
    required this.pc,
    required this.capturedAt,
    this.sampleTrack,
    required this.onRemote,
    required this.onTakeOver,
  });

  final RemotePlayback pc;
  final DateTime capturedAt;
  final Track? sampleTrack;
  final VoidCallback onRemote;
  final VoidCallback? onTakeOver;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final cover = sampleTrack?.cover;
    final ink = c.tintInk(cover?.hue ?? 232);
    return _CardViewport(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  // 卡片只出现在以设备名命名的标签里，标题不再重复设备名。
                  child: Text(
                    context.l10n.currentPlayback,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.4,
                      color: c.fg,
                    ),
                  ),
                ),
                if (pc.playing) _Pulse(color: ink),
                const SizedBox(width: 6),
                Text(
                  pc.playing ? context.l10n.playing : context.l10n.paused,
                  style: TextStyle(fontSize: 12, color: c.fg2),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox.square(
                  dimension: 56,
                  child: cover != null
                      ? CoverImage(cover, radius: 10)
                      : Icon(Icons.album_rounded, size: 44, color: c.fg3),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pc.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.15,
                          color: c.fg,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        [
                          context.l10n.pcArtist(pc.artist),
                          if (sampleTrack != null) sampleTrack!.album,
                        ].where((s) => s.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.fg2),
                      ),
                      const SizedBox(height: 8),
                      _LiveProgress(pc: pc, capturedAt: capturedAt, color: ink),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _PillButton(
                    icon: Icons.settings_remote_rounded,
                    label: context.l10n.remoteControl,
                    filled: false,
                    onTap: onRemote,
                  ),
                ),
                if (onTakeOver case final takeOver?) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PillButton(
                      icon: Icons.phone_android_rounded,
                      label: context.l10n.handoffToPhone,
                      filled: true,
                      onTap: takeOver,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片可留在同一个长分区中。退出视口时一并关闭状态点和进度时钟。
class _CardViewport extends StatefulWidget {
  const _CardViewport({required this.child});
  final Widget child;
  @override
  State<_CardViewport> createState() => _CardViewportState();
}

class _CardViewportState extends State<_CardViewport> with PageActivity {
  ScrollPosition? _position;
  bool _pending = false;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Scrollable.maybeOf(context)?.position;
    if (next != _position) {
      _position?.removeListener(_schedule);
      _position = next;
      _position?.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void onPageActivityChanged(bool active) {
    if (active) _schedule();
  }

  void _schedule() {
    if (!pageActive || _pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!mounted || !pageActive) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final viewport = RenderAbstractViewport.maybeOf(box);
      final visible =
          viewport == null ||
          MatrixUtils.transformRect(
            box.getTransformTo(viewport),
            box.paintBounds,
          ).overlaps(viewport.paintBounds);
      if (visible != _visible) setState(() => _visible = visible);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    return TickerMode(enabled: _visible, child: widget.child);
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.icon,
    required this.label,
    required this.filled,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fg = filled ? c.bg : c.fg;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: filled ? c.fg : c.surfaceHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.color});
  final Color color;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with VisualTicks {
  final _phase = ValueNotifier(0.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    visualRate = Motion.reduced(context) ? null : VisualRate.calm;
  }

  @override
  void onVisualTick(Duration delta) {
    _phase.value = (_phase.value + delta.inMicroseconds / 1000000) % 2;
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(6),
      painter: _PulsePainter(_phase, widget.color),
    ),
  );
}

class _PulsePainter extends CustomPainter {
  _PulsePainter(this.phase, this.color) : super(repaint: phase);
  final ValueNotifier<double> phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = .675 + .325 * math.cos(phase.value * math.pi);
    canvas.drawCircle(
      size.center(Offset.zero),
      3,
      Paint()..color = color.withValues(alpha: color.a * opacity),
    );
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.phase != phase || old.color != color;
}

/// 复用播放进度时钟，时间文字每秒变化一次。
class _LiveProgress extends StatefulWidget {
  const _LiveProgress({
    required this.pc,
    required this.capturedAt,
    required this.color,
  });
  final RemotePlayback pc;
  final DateTime capturedAt;
  final Color color;
  @override
  State<_LiveProgress> createState() => _LiveProgressState();
}

class _LiveProgressState extends State<_LiveProgress> with VisualTicks {
  final _fraction = ValueNotifier<double>(0);
  final _seconds = ValueNotifier<int>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
    _rate();
  }

  @override
  void didUpdateWidget(_LiveProgress old) {
    super.didUpdateWidget(old);
    _sync();
    _rate();
  }

  void _rate() {
    final pc = widget.pc;
    visualRate = pc.playing && pc.durationMs > 0
        ? VisualRate.forTrack(
            Duration(milliseconds: pc.durationMs),
            pc.playbackRate,
          )
        : null;
  }

  @override
  void onVisualTick(Duration delta) => _sync();

  void _sync() {
    final pc = widget.pc;
    final elapsed = pc.playing
        ? DateTime.now().difference(widget.capturedAt).inMilliseconds *
              pc.playbackRate
        : 0;
    final ms = (pc.positionMs + elapsed).round().clamp(
      0,
      pc.durationMs < 0 ? 0 : pc.durationMs,
    );
    _fraction.value = pc.durationMs > 0 ? ms / pc.durationMs : 0;
    _seconds.value = ms ~/ 1000;
  }

  @override
  void dispose() {
    _fraction.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(
      fontSize: 11,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _seconds,
          builder: (context, s, _) =>
              Text(formatDuration(Duration(seconds: s)), style: style),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 3,
              child: RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: _fraction,
                  builder: (context, f, _) => LinearProgressIndicator(
                    value: f,
                    backgroundColor: c.hair,
                    color: widget.color,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          formatDuration(Duration(milliseconds: widget.pc.durationMs)),
          style: style,
        ),
      ],
    );
  }
}
