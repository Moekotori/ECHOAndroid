import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/sheet_pull.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';

/// 有未保存改动时离开编辑页的确认。返回 true 表示放弃改动。
Future<bool> confirmDiscardTags(BuildContext context) async {
  EchoHaptics.mediumImpact(context);
  final c = EchoColors.of(context);
  final discard = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    barrierColor: c.isDark ? const Color(0x85000000) : const Color(0x4D14141E),
    sheetAnimationStyle: AnimationStyle(
      duration: Motion.of(context, const Duration(milliseconds: 380)),
      reverseDuration: Motion.of(context, const Duration(milliseconds: 220)),
      curve: Motion.emphasized,
      reverseCurve: Motion.exit,
    ),
    builder: (_) => SheetPullDown(child: const _DiscardSheet()),
  );
  return discard ?? false;
}

class _DiscardSheet extends StatelessWidget {
  const _DiscardSheet();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 14 + bottom),
      decoration: BoxDecoration(
        color: c.isDark ? const Color(0xFF1D1D23) : const Color(0xFFFFFFFF),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.tagDiscardTitle,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            l.tagDiscardDetail,
            style: TextStyle(fontSize: 14, color: c.fg2),
          ),
          const SizedBox(height: 20),
          _Button(
            label: l.tagKeepEditing,
            filled: true,
            onTap: () => Navigator.of(context).pop(false),
          ),
          const SizedBox(height: 8),
          _Button(
            label: l.tagDiscard,
            filled: false,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.label,
    required this.filled,
    required this.onTap,
  });
  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      semanticLabel: label,
      onTap: () {
        EchoHaptics.selectionClick(context);
        onTap();
      },
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? c.fg : c.surfaceHigh.withValues(alpha: .6),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: filled ? c.bg : const Color(0xFFE5484D),
          ),
        ),
      ),
    );
  }
}
