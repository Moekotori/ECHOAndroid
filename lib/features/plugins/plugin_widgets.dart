import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_switch.dart';
import '../../design/glass.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';

/// 跑一个插件操作；出错时给一条轻提示，成功且给了 [success] 时也提示。
Future<void> pluginWork(
  BuildContext context,
  Future<void> Function() work, {
  String? success,
}) async {
  try {
    await work();
    if (context.mounted && success != null) showEchoToast(context, success);
  } on Object {
    if (context.mounted) showEchoToast(context, context.l10n.pluginError);
  }
}

/// 开关和刻度的强调色，与设置页一致：默认黑白，打开「强调色跟随封面」后用封面色。
Color pluginAccent(BuildContext context) {
  final c = EchoColors.of(context);
  final settings = context
      .dependOnInheritedWidgetOfExactType<SettingsScope>()
      ?.notifier;
  return settings?.flag('coverAccent') == true
      ? c.tintInk(CoverTint.of(context))
      : c.fg;
}

/// 插件各页的分组卡片：行与行之间一条从文字起点画起的细线。
class PluginCard extends StatelessWidget {
  const PluginCard({super.key, required this.children, this.inset = 16});
  final List<Widget> children;

  /// 细线起点。带图标方块的行传 [PluginTile.inset]。
  final double inset;

  @override
  Widget build(BuildContext context) => GlassCard(
    radius: 20,
    clip: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) PluginDivider(inset: inset),
          child,
        ],
      ],
    ),
  );
}

class PluginDivider extends StatelessWidget {
  const PluginDivider({super.key, this.inset = 16});
  final double inset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(start: inset),
    child: SizedBox(
      height: .5,
      child: ColoredBox(
        color: EchoColors.of(context).isDark
            ? const Color(0x1FFFFFFF)
            : const Color(0x1A111118),
      ),
    ),
  );
}

/// 行首的中性灰方块：放图标，或插件名的首字。
class PluginTile extends StatelessWidget {
  const PluginTile.icon(IconData this.icon, {super.key}) : name = null;
  const PluginTile.letter(String this.name, {super.key}) : icon = null;

  final IconData? icon;
  final String? name;

  /// 带方块的行，文字起点到卡片左缘的距离。
  static const inset = 62.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final letter = name?.trim().characters.firstOrNull?.toUpperCase();
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(9),
      ),
      child: icon != null || letter == null
          ? Icon(icon ?? Icons.extension_outlined, size: 18, color: c.fg)
          : ExcludeSemantics(
              child: Text(
                letter,
                style: TextStyle(
                  fontSize: 15,
                  height: 1,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
            ),
    );
  }
}

/// 一行：左边标题和说明，右边数值、控件或箭头。单行 52 高，有说明时由内容撑开。
class PluginRow extends StatelessWidget {
  const PluginRow({
    super.key,
    required this.label,
    this.sub,
    this.subLines = 2,
    this.leading,
    this.value,
    this.valueColor,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.enabled = true,
    this.labelColor,
  });

  final String label;
  final String? sub, value;
  final int subLines;
  final Widget? leading, trailing;
  final Color? labelColor, valueColor;

  /// 进入下一级页面的行在最右边画一个小箭头。
  final bool chevron;
  final VoidCallback? onTap;

  /// 为假时整行变淡且不响应。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final tight = trailing != null || chevron;
    final inset = PluginRowInset.of(context);
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          inset,
          13,
          tight && inset >= 4 ? inset - 4 : inset,
          13,
        ),
        child: Row(
          children: [
            if (leading case final leading?) ...[
              leading,
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 22 / 16,
                      color: labelColor ?? c.fg,
                    ),
                  ),
                  if (sub case final sub?)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        sub,
                        maxLines: subLines,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 18 / 13,
                          color: c.fg2,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (value case final value?) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 22 / 16,
                    color: valueColor ?? c.fg2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
            if (trailing case final trailing?) ...[
              const SizedBox(width: 12),
              trailing,
            ],
            if (chevron)
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
          ],
        ),
      ),
    );
    final row = onTap == null
        ? body
        : PressHighlight(
            onTap: enabled ? onTap : null,
            semanticLabel: label,
            child: body,
          );
    return enabled ? row : Opacity(opacity: .4, child: row);
  }
}

/// 行左右的留白，默认 16。插件自己的卡片已有内边距，里面的参数行用 0。
class PluginRowInset extends InheritedWidget {
  const PluginRowInset({super.key, required this.inset, required super.child});
  final double inset;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginRowInset>()?.inset ?? 16;

  @override
  bool updateShouldNotify(PluginRowInset old) => old.inset != inset;
}

/// 插件界面里的按钮：浅底胶囊，文字用插件给的颜色；[onTap] 为空时变淡。
class PluginButton extends StatelessWidget {
  const PluginButton({
    super.key,
    required this.label,
    required this.onTap,
    this.color,
    this.radius = 20,
  });

  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .96,
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedOpacity(
        opacity: onTap == null ? .4 : 1,
        duration: const Duration(milliseconds: 160),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.fg.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(radius),
          ),
          child: ExcludeSemantics(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                height: 20 / 14.5,
                fontWeight: FontWeight.w500,
                color: color ?? c.fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 开关行：点整行或拨开关都会切换。
class PluginSwitchRow extends StatelessWidget {
  const PluginSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.sub,
  });

  final String label;
  final String? sub;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => PluginRow(
    label: label,
    sub: sub,
    onTap: () => onChanged(!value),
    trailing: EchoSwitch(
      value: value,
      onChanged: onChanged,
      activeColor: pluginAccent(context),
    ),
  );
}

/// 卡片上方的小组标题。
class PluginHeading extends StatelessWidget {
  const PluginHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 18 / 13,
        fontWeight: FontWeight.w500,
        color: EchoColors.of(context).fg2,
      ),
    ),
  );
}

/// 卡片下方的一行小字注释。
class PluginFootnote extends StatelessWidget {
  const PluginFootnote(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        height: 18 / 12,
        color: color ?? EchoColors.of(context).fg3,
      ),
    ),
  );
}

/// 卡片下方靠右的文字操作，例如「恢复默认」。
class PluginTextAction extends StatelessWidget {
  const PluginTextAction({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: Padding(
      padding: const EdgeInsets.only(top: 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: PressHighlight(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: 18 / 13,
                color: EchoColors.of(context).fg2,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
