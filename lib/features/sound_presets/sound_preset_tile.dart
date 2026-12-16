import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import 'sound_wave.dart';
import '../../design/glass.dart';

/// 预设库里的一格：示意波形、名称和一句说明。选中时描边并让波形动起来。
class SoundPresetTile extends StatelessWidget {
  const SoundPresetTile({
    super.key,
    required this.preset,
    required this.label,
    required this.detail,
    required this.selected,
    required this.live,
    required this.accent,
    required this.onTap,
  });

  final PlaybackSoundPreset preset;
  final String label, detail;

  /// 是存档里的当前预设。
  final bool selected;

  /// 预设音效正在实际生效（开着且未被旁路）。
  final bool live;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final d = Motion.of(context, Motion.medium);
    final ink = selected ? (live ? accent : c.fg2) : c.fg3;
    return Semantics(
      selected: selected,
      button: true,
      label: '$label\n$detail',
      excludeSemantics: true,
      child: Pressable(
        scale: .96,
        onTap: onTap,
        child: GlassCard(
          radius: 18,
          color: selected ? c.surfaceHigh : c.surface,
          child: AnimatedContainer(
            duration: d,
            curve: Motion.emphasized,
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                width: 1.5,
                color: selected
                    ? ink.withValues(alpha: live ? .9 : .5)
                    : Colors.transparent,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 28,
                  child: SoundWave(
                    preset: preset,
                    color: ink,
                    amplitude: selected ? 1 : .85,
                    animate: selected && live,
                    strokeWidth: 1.6,
                    samples: 48,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                    ),
                    AnimatedScale(
                      scale: selected ? 1 : 0,
                      duration: d,
                      curve: Motion.springOf(context),
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: ink,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
