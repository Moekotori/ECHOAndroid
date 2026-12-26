import 'package:echo_platform/echo_platform.dart' show LocalAudioOutput;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'player_controller.dart';

/// 迷你栏里的输出标签。USB 输出用金色：极淡的金色底、带一点光泽的金字；
/// 系统输出保持中性灰。
class OutputBadge extends StatelessWidget {
  const OutputBadge({
    super.key,
    required this.label,
    required this.usb,
    this.icon,
    this.onTap,
  });

  /// 同一播放会话旋转或折叠后仍显示当前输出。系统通道只在能选择设备时显示。
  static OutputBadge? forPlayer(
    BuildContext context, {
    required VoidCallback? onTap,
    IconData deviceIcon = Icons.smartphone_rounded,
  }) {
    final player = PlayerScope.of(context);
    final local = player.track == null || player.onSystemOutput;
    if (local && onTap == null) return null;
    final label = local
        ? context.l10n.local
        : player.audioOutput == LocalAudioOutput.usbReady
        ? context.l10n.exclusiveReady
        : player.outputLabel(context.l10n);
    final usb =
        !local &&
        (player.isNative ? player.exclusive : label.startsWith('USB'));
    return OutputBadge(
      label: label,
      usb: usb,
      icon: onTap != null && !usb ? deviceIcon : null,
      onTap: onTap,
    );
  }

  final String label;
  final bool usb;

  /// 不传时按输出类型选 USB 或扬声器图标。
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) {
      return LayoutBuilder(
        builder: (context, box) => _badge(
          context,
          compact: box.maxWidth < 84,
          textOnly: box.maxWidth < 56,
        ),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: context.l10n.controlPlaybackOn,
      value: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < (usb && label.startsWith('USB') ? 28 : 56)
              ? SizedBox(
                  width: 40,
                  height: 22,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon ??
                              (usb
                                  ? Icons.usb_rounded
                                  : Icons.smartphone_rounded),
                          size: 17,
                          color: EchoColors.of(context).fg,
                        ),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 13,
                          color: EchoColors.of(context).fg,
                        ),
                      ],
                    ),
                  ),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 22),
                  child: Align(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: _badge(
                      context,
                      compact: box.maxWidth < 84,
                      textOnly: box.maxWidth < 72,
                      folded: box.maxWidth < 44,
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _badge(
    BuildContext context, {
    required bool compact,
    required bool textOnly,
    bool folded = false,
  }) {
    final c = EchoColors.of(context);
    final shortUsb = compact && usb && label.startsWith('USB');
    final text = Text(
      shortUsb ? 'USB' : label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: .2,
        height: 1.2,
        color: usb ? const Color(0xFFFFFFFF) : c.fg,
      ),
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!textOnly) ...[
          Icon(
            icon ?? (usb ? Icons.usb_rounded : Icons.speaker_rounded),
            size: 11,
            color: usb ? const Color(0xFFFFFFFF) : c.fg,
          ),
          const SizedBox(width: 3),
        ],
        Flexible(
          child: shortUsb
              ? FittedBox(fit: BoxFit.scaleDown, child: text)
              : text,
        ),
        if (onTap != null && !folded)
          Icon(
            Icons.expand_more_rounded,
            size: 12,
            color: usb ? const Color(0xFFFFFFFF) : c.fg,
          ),
      ],
    );

    if (!usb) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(6),
        ),
        child: content,
      );
    }

    final gold = c.isDark ? _Gold.dark : _Gold.light;
    return Container(
      // 收起导航栏后右边多了展开按钮，保留 USB 字样和完整的点击区域。
      padding: EdgeInsets.symmetric(horizontal: folded ? 3 : 6, vertical: 2),
      decoration: BoxDecoration(
        color: gold.fill,
        borderRadius: BorderRadius.circular(6),
      ),
      // 白色内容经渐变着色，得到斜向的金属光泽。
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gold.ink,
          stops: const [0, .5, 1],
        ).createShader(rect),
        child: content,
      ),
    );
  }
}

class _Gold {
  const _Gold(this.fill, this.ink);
  final Color fill;
  final List<Color> ink;

  static const light = _Gold(Color(0x1FC9A040), [
    Color(0xFFB8892A),
    Color(0xFF94681A),
    Color(0xFFB8892A),
  ]);

  static const dark = _Gold(Color(0x26D9B25A), [
    Color(0xFFEDD08A),
    Color(0xFFCFA548),
    Color(0xFFEDD08A),
  ]);
}
