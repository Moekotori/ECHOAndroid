import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../design/echo_haptics.dart';
import '../../design/page_activity.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/phosphor/phosphor_tone.dart';
import '../lyrics/terminal/terminal_tone.dart';
import 'hold_scrub.dart';
import 'player_controller.dart';
import 'seek_scrub.dart';

/// 「终端」播放器底部：方块进度条、时间与播放方式、htop 式功能键。
///
/// 进度条点按跳转，左右拖动时先预览时间，松手再跳。功能键的序号反白，
/// 上一首、下一首按住快退快进，播放方式按住打开完整列表。
class PhosphorControls extends StatefulWidget {
  const PhosphorControls({
    super.key,
    required this.player,
    required this.frame,
    required this.mode,
    required this.sleep,
    required this.onSeek,
    required this.onScrub,
    required this.onMode,
    required this.onModes,
    required this.onQueue,
  });

  final PlayerController player;

  /// 播放时逐帧通知，只重绘进度条的方格。
  final ValueListenable<double> frame;
  final String mode;

  /// 睡眠定时：0 未开，-1 本曲结束，其余为剩余分钟。
  final int sleep;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onScrub;
  final VoidCallback? onMode;
  final VoidCallback onModes, onQueue;

  @override
  State<PhosphorControls> createState() => _PhosphorControlsState();
}

class _PhosphorControlsState extends State<PhosphorControls>
    with PageActivity, SeekBarGestures<PhosphorControls> {
  double? get _drag => seekPreview;

  @override
  Object get seekTarget => seekIdentity(widget.player);

  /// 进度与时间自己的走表：[PhosphorControls.frame] 是动效时钟，系统关闭动画时
  /// 不走，进度条不能只靠它刷新。
  final _beat = ValueNotifier(0);
  Timer? _timer;
  late Listenable _repaint = Listenable.merge([widget.frame, _beat]);

  @override
  void onPageActivityChanged(bool active) => _syncTimer();

  @override
  void didUpdateWidget(PhosphorControls old) {
    super.didUpdateWidget(old);
    if (old.frame != widget.frame) {
      _repaint = Listenable.merge([widget.frame, _beat]);
    }
    _syncTimer();
  }

  void _syncTimer() {
    final run = pageActive && widget.player.playing;
    if (run && _timer == null) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _beat.value++,
      );
    } else if (!run && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _beat.dispose();
    super.dispose();
  }

  void _release(double f) {
    final total = widget.player.duration;
    final end = total - const Duration(seconds: 1);
    final to = total * f;
    EchoHaptics.lightImpact(context);
    widget.onSeek(end.isNegative ? Duration.zero : (to > end ? end : to));
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final l10n = context.l10n;
    final playing = player.playing || player.buffering;
    final time = terminalText(
      11.5,
      PhosphorTone.dim,
    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final sleep = switch (widget.sleep) {
      0 => '',
      -1 => ' · zz eot',
      final m => ' · zz ${m}m',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        seekBar(
          enabled: player.duration > Duration.zero,
          onDragStart: () => EchoHaptics.selectionClick(context),
          onSeek: _release,
          child: SizedBox(
            height: 26,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _BlockBar(
                  player: player,
                  drag: _drag,
                  frame: widget.frame,
                  repaint: _repaint,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: _beat,
          builder: (context, _) {
            final total = player.duration;
            final at = _drag == null ? player.position : total * _drag!;
            final left = total - at;
            return Row(
              children: [
                Text(
                  formatDuration(at),
                  style: _drag == null
                      ? time
                      : time.copyWith(color: PhosphorTone.ink),
                ),
                Expanded(
                  child: Text(
                    '${widget.mode}$sleep',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: time.copyWith(color: PhosphorTone.faint),
                  ),
                ),
                Text(
                  '-${formatDuration(left.isNegative ? Duration.zero : left)}',
                  style: time,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _Key(
              n: 1,
              label: 'Mode',
              semantic: l10n.playModeSemantics(
                player.playMode.localizedLabel(l10n),
              ),
              onTap: widget.onMode,
              onLongPress: widget.onMode == null ? null : widget.onModes,
            ),
            _Key(
              n: 2,
              label: 'Prev',
              semantic: l10n.previousTrack,
              onTap: player.previous,
              scrub: (player, false, widget.onScrub),
            ),
            _Key(
              n: 3,
              label: playing ? 'Pause' : 'Play',
              semantic: playing ? l10n.pause : l10n.play,
              onTap: player.toggle,
              primary: true,
            ),
            _Key(
              n: 4,
              label: 'Next',
              semantic: l10n.nextTrack,
              onTap: player.next,
              scrub: (player, true, widget.onScrub),
            ),
            _Key(
              n: 5,
              label: 'Queue',
              semantic: l10n.playQueue,
              onTap: widget.onQueue,
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// 一个功能键：反白的序号加标签。
class _Key extends StatelessWidget {
  const _Key({
    required this.n,
    required this.label,
    required this.semantic,
    required this.onTap,
    this.onLongPress,
    this.primary = false,
    this.scrub,
  });

  final int n;
  final String label, semantic;
  final VoidCallback? onTap, onLongPress;
  final bool primary;

  /// 按住快退快进：播放器、方向、跳转后的校准。
  final (PlayerController, bool, VoidCallback)? scrub;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color = !enabled
        ? PhosphorTone.faint
        : primary
        ? PhosphorTone.ink
        : PhosphorTone.accent;
    Widget key = Pressable(
      semanticLabel: semantic,
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        height: 46,
        child: LayoutBuilder(
          builder: (context, box) {
            // 窄屏或大字下，序号放在标签上方，五个完整的按钮仍各占一格。
            final stacked =
                box.maxWidth <
                16 + MediaQuery.textScalerOf(context).scale(12.5) * 3.7;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Flex(
                  direction: stacked ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      color: enabled ? PhosphorTone.accent : PhosphorTone.faint,
                      child: Text(
                        '$n',
                        style: terminalText(
                          10.5,
                          PhosphorTone.bg,
                          weight: FontWeight.w500,
                        ).copyWith(height: 1.25),
                      ),
                    ),
                    const SizedBox(width: 4, height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style:
                          terminalText(
                            12.5,
                            color,
                            weight: primary ? FontWeight.w500 : null,
                          ).copyWith(
                            shadows: primary ? PhosphorTone.glow(.8) : null,
                          ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    if (scrub case (final player, final forward, final onSeek)) {
      key = HoldScrub(
        player: player,
        forward: forward,
        onSeek: onSeek,
        child: key,
      );
    }
    return Expanded(child: key);
  }
}

/// 一排方块格子组成的进度条，已播放的格子点亮，正在走的那格半亮。
class _BlockBar extends CustomPainter {
  _BlockBar({
    required this.player,
    required this.drag,
    required this.frame,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final PlayerController player;
  final double? drag;
  final ValueListenable<double> frame;

  static const _cell = 6.0, _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final count = ((size.width + _gap) / (_cell + _gap)).floor();
    if (count <= 0) return;
    final pitch = (size.width + _gap) / count;
    final width = pitch - _gap;
    final h = drag != null ? 12.0 : 10.0;
    final total = player.duration.inMilliseconds;
    final fraction =
        drag ??
        (total <= 0
            ? 0.0
            : (player.position.inMilliseconds / total).clamp(0.0, 1.0));
    final top = (size.height - h) / 2;
    final lit = fraction * count;
    final on = Paint()..color = PhosphorTone.accent;
    final off = Paint()..color = PhosphorTone.line;
    final glow = Paint()
      ..color = PhosphorTone.accent.withValues(alpha: .35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    final litPath = Path();
    for (var i = 0; i < count; i++) {
      final r = Rect.fromLTWH(i * pitch, top, width, h);
      if (i + 1 <= lit) {
        litPath.addRect(r);
      } else if (i < lit) {
        canvas.drawRect(r, off);
        canvas.drawRect(
          r,
          Paint()
            ..color = PhosphorTone.accent.withValues(
              alpha: .25 + .75 * (lit - i),
            ),
        );
      } else {
        canvas.drawRect(r, off);
      }
    }
    canvas.drawPath(litPath, glow);
    canvas.drawPath(litPath, on);
    // 播放头：最后一格点亮的格子发白、带一圈呼吸的光晕。
    final head = lit.floor() - 1;
    if (head >= 0) {
      final pulse = .5 + .5 * math.sin(frame.value * 5.2);
      final r = Rect.fromLTWH(head * pitch, top, width, h);
      canvas.drawRect(
        r.inflate(2),
        Paint()
          ..color = PhosphorTone.accent.withValues(alpha: .35 + .4 * pulse)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawRect(r, Paint()..color = PhosphorTone.ink);
    }
  }

  @override
  // 换歌、暂停和跳转仍由外层播放器更新，播放时钟只触发 paint。
  bool shouldRepaint(_BlockBar old) => true;
}
