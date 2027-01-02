import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/rise_swap.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'playback_transition.dart';
import '../settings/local_audio_capabilities.dart';
import 'player_controller.dart';
import 'player_settings_sheet.dart';

/// 当前曲目下方的「接下来」：右侧切换下一首怎么接进来（无缝、淡入淡出、智能过渡）。
/// 跟着当前曲目走：换歌时旧的收起、新的展开，中间的行顺滑挪位。
class QueueNextLabel extends StatelessWidget {
  const QueueNextLabel({
    super.key,
    required this.label,
    required this.open,
    required this.player,
  });
  final String label;
  final PlayerController player;

  /// 这一行是不是当前曲目；不是时收起。
  final bool open;

  static const height = 40.0;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: open ? 1 : 0),
    duration: Motion.of(context, const Duration(milliseconds: 420)),
    curve: Motion.emphasized,
    child: _LabelRow(label: label, player: player),
    builder: (context, t, child) => t == 0
        ? const SizedBox(width: double.infinity)
        : ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: Opacity(opacity: t, child: child),
            ),
          ),
  );
}

class _LabelRow extends StatelessWidget {
  const _LabelRow({required this.label, required this.player});
  final String label;
  final PlayerController player;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 6, 10, 0),
    child: SizedBox(
      height: QueueNextLabel.height - 6,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: .3,
                color: EchoColors.of(context).fg3,
              ),
            ),
          ),
          // 没接设置（单独测试队列时）就只显示标题。
          if (SettingsScope.maybeOf(context) case final settings?
              when !isIosAudioHost)
            Flexible(
              flex: 3,
              child: TransitionToggle(player: player, settings: settings),
            ),
        ],
      ),
    ),
  );
}

IconData transitionIcon(PlaybackTransition t) => switch (t) {
  PlaybackTransition.gapless => Icons.east_rounded,
  PlaybackTransition.fade => Icons.blur_linear_rounded,
  PlaybackTransition.smart => Icons.auto_awesome_rounded,
};

/// 点按或长按都先展示当前组合与输出限制，明确选择后才生效。
class TransitionToggle extends StatelessWidget {
  const TransitionToggle({
    super.key,
    required this.player,
    required this.settings,
  });
  final PlayerController player;
  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = settings;
    final t = PlaybackTransition.of(s);
    final inactive = t.inactiveFor(player, s);
    // Exclusive USB can block smart mixing without blocking volume fades.
    final fadeAvailable =
        t == PlaybackTransition.smart &&
        s.flag('trackFade') &&
        !outputEffectsOff(player, s);
    final disabled = inactive && !fadeAvailable;
    final color = disabled ? c.fg3 : c.fg2;
    final summary = t.summary(
      l10n,
      s,
      onlySmartInactive: inactive && fadeAvailable,
    );
    final label = disabled ? '$summary · ${l10n.inactive}' : summary;
    final reason = transitionRestriction(l10n, player, s);
    void open() {
      EchoHaptics.selectionClick(context);
      showQueueTransitions(context);
    }

    return Pressable(
      scale: .94,
      semanticLabel: [l10n.playbackTransitions, summary, ?reason].join(' · '),
      onTap: open,
      onLongPress: open,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        // 换过渡时宽度顺滑伸缩，图标和文字一起交接。
        child: AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RiseSwap(
                value: t,
                distance: 6,
                child: Icon(transitionIcon(t), size: 15, color: color),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: RiseSwap(
                  value: label,
                  distance: 6,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ),
              Icon(Icons.expand_more_rounded, size: 16, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

/// 换歌时列表跟着当前曲目走：原来停在当前曲目附近才跟，用户翻到别处就不打扰。
/// [offsetOf] 给出某一首停在「上两首露在上面」时的滚动位置。
void followQueueCurrent(
  ScrollController scroll, {
  required int? from,
  required int? to,
  required double Function(int index) offsetOf,
  required Duration duration,
}) {
  if (from == null || to == null || from == to || !scroll.hasClients) return;
  final position = scroll.position;
  // 原来的当前曲目还在可视范围内时才跟。
  final before = offsetOf(from);
  if ((position.pixels - before).abs() > position.viewportDimension * .6) {
    return;
  }
  final target = offsetOf(to)
      .clamp(
        position.minScrollExtent,
        math.max(position.minScrollExtent, position.maxScrollExtent),
      )
      .toDouble();
  if (duration == Duration.zero) {
    scroll.jumpTo(target);
  } else {
    scroll.animateTo(target, duration: duration, curve: Motion.emphasized);
  }
}
