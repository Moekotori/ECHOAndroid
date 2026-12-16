import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';
import 'press_highlight.dart';
import 'sheet_frame.dart';

/// 底部操作弹层：一列「图标 + 文字」，点一行收起并返回它的值。
///
/// [leading]、[note] 给头部加小图和一行说明；[destructive] 里的值用警示色，
/// 排在最后。[more] 是低频操作，收在 [moreLabel] 一行里，点开就地展开。
Future<T?> showActionSheet<T>(
  BuildContext context, {
  required String title,
  required List<(T, IconData, String)> rows,
  List<(T, IconData, String)> more = const [],
  String? moreLabel,
  Widget? leading,
  String? note,
  Set<T> destructive = const {},
}) => showEchoSheet<T>(
  context,
  builder: (context) => SheetFrame(
    title: title,
    note: note,
    leading: leading,
    children: [
      Flexible(
        child: _ActionList<T>(
          rows: rows,
          more: moreLabel == null ? const [] : more,
          moreLabel: moreLabel,
          leading: leading != null,
          destructive: destructive,
        ),
      ),
    ],
  ),
);

class _ActionList<T> extends StatefulWidget {
  const _ActionList({
    required this.rows,
    required this.more,
    required this.moreLabel,
    required this.leading,
    required this.destructive,
  });

  final List<(T, IconData, String)> rows, more;
  final String? moreLabel;
  final bool leading;
  final Set<T> destructive;

  @override
  State<_ActionList<T>> createState() => _ActionListState<T>();
}

class _ActionListState<T> extends State<_ActionList<T>>
    with SingleTickerProviderStateMixin {
  bool _open = false;

  /// 展开动画：抽屉长高和每行浮现都挂在它上面，彼此不会错拍。
  late final _grow = AnimationController(vsync: this);

  void _pick(T value) {
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(value);
  }

  void _expand() {
    HapticFeedback.selectionClick();
    setState(() => _open = true);
    _grow.duration = Motion.of(context, const Duration(milliseconds: 380));
    _grow.forward(from: 0);
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final danger = widget.destructive;
    Widget row((T, IconData, String) r) => _Row(
      icon: r.$2,
      label: r.$3,
      leading: widget.leading,
      danger: danger.contains(r.$1),
      onTap: () => _pick(r.$1),
    );
    final dangerRows = [
      for (final r in widget.rows)
        if (danger.contains(r.$1)) r,
    ];
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in widget.rows)
            if (!danger.contains(r.$1)) row(r),
          // 「更多操作」点开后这一行让位给低频操作：抽屉从这一行的高度开始长高，
          // 每行在轮到它的空间打开时浮现。
          if (widget.more.isNotEmpty)
            if (_open)
              _Unfold(
                animation: _grow,
                count: widget.more.length,
                children: [for (final r in widget.more) row(r)],
              )
            else
              _Row(
                icon: Icons.more_horiz_rounded,
                label: widget.moreLabel!,
                leading: widget.leading,
                muted: true,
                onTap: _expand,
              ),
          if (dangerRows.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
              child: Container(height: .5, color: c.line),
            ),
            for (final r in dangerRows) row(r),
          ],
        ],
      ),
    );
  }
}

/// 展开的低频操作：高度从一行长到全部，第 i 行在它那段空间露出时淡入上浮。
class _Unfold extends StatelessWidget {
  const _Unfold({
    required this.animation,
    required this.count,
    required this.children,
  });

  final Animation<double> animation;
  final int count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final height = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
    );
    return AnimatedBuilder(
      animation: height,
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          // 起点就是「更多操作」那一行的高度，点下去不跳。
          heightFactor: 1 / count + (1 - 1 / count) * height.value,
          child: child,
        ),
      ),
      child: Column(
        children: [
          for (final (i, child) in children.indexed)
            _RowIn(
              animation: animation.drive(
                CurveTween(
                  curve: Interval(
                    i / count * .55,
                    (i / count * .55 + .45).clamp(0, 1),
                    curve: Curves.easeOutCubic,
                  ),
                ),
              ),
              child: child,
            ),
        ],
      ),
    );
  }
}

class _RowIn extends StatelessWidget {
  const _RowIn({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: animation,
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 8 * (1 - animation.value)),
        child: child,
      ),
      child: child,
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.leading,
    required this.onTap,
    this.danger = false,
    this.muted = false,
  });

  final IconData icon;
  final String label;
  final bool leading, danger;

  /// 「更多操作」这类入口行：文字用次一级颜色，不和操作本身抢眼。
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = danger
        ? EchoColors.danger
        : muted
        ? c.fg2
        : c.fg;
    return PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        height: 46,
        child: Padding(
          // 有头图时图标居中排在它正下方，文字和标题左缘对齐。
          padding: EdgeInsets.only(left: leading ? 20 : 24, right: 24),
          child: Row(
            children: [
              SizedBox(
                width: leading ? 46 : 21,
                child: Icon(
                  icon,
                  size: 21,
                  color: danger ? EchoColors.danger : c.fg2,
                ),
              ),
              SizedBox(width: leading ? 13 : 16),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 15, height: 1.2, color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
