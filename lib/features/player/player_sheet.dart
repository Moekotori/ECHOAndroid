import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/motion.dart';
import '../../design/sheet_frame.dart';
import '../../design/sheet_pull.dart';

/// 播放页的底部抽屉：浮起的圆角卡片，标题、可选副标题和右侧附件。
Future<T?> showPlayerSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  String? Function(BuildContext)? subtitleBuilder,
  Listenable? listenable,
  Widget? trailing,
  bool tall = false,
  bool dimBackground = true,
  double? heightFactor,
  required WidgetBuilder builder,
}) {
  final c = EchoColors.of(context);
  // 抽屉挂在根导航上，带上播放页当前的封面色。
  final hue = CoverTint.of(context);
  Widget frame({bool side = false}) {
    Widget buildFrame() => _Frame(
      title: title,
      subtitle: subtitle,
      subtitleBuilder: subtitleBuilder,
      trailing: trailing,
      tall: tall,
      side: side,
      heightFactor: side ? null : heightFactor,
      child: Builder(builder: builder),
    );
    return listenable == null
        ? buildFrame()
        : ListenableBuilder(
            listenable: listenable,
            builder: (_, _) => buildFrame(),
          );
  }

  // The queue can be dragged completely offscreen before its route pops.
  // A fading scrim would leave the player dark for a few extra frames.
  final barrier = !dimBackground
      ? const Color(0x00000000)
      : c.isDark
      ? const Color(0x85000000)
      : const Color(0x4D14141E);
  // 平板横屏的长列表（播放队列等）改从右侧滑出，占满高度，不挡住左侧内容。
  if (tall && useTabletLandscape(context)) {
    return showGeneralDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: barrier,
      transitionDuration: Motion.of(context, Motion.medium),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: 420,
          height: double.infinity,
          // 对话框路由不带 Material，补一层透明的给文字样式和墨水效果。
          child: Material(
            type: MaterialType.transparency,
            child: CoverTint(hue: hue, child: frame(side: true)),
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Motion.emphasized,
          reverseCurve: Motion.exit,
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    // Keep the player and its system bars steady while the queue slides.
    requestFocus: dimBackground ? null : false,
    enableDrag: !tall,
    useSafeArea: true,
    constraints: echoSheetConstraints,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    barrierColor: barrier,
    sheetAnimationStyle: sheetMotion(context),
    builder: (context) => SheetPullDown(
      dragSurface: tall,
      child: CoverTint(hue: hue, child: frame()),
    ),
  );
}

class _Frame extends StatelessWidget {
  const _Frame({
    required this.title,
    required this.subtitle,
    required this.subtitleBuilder,
    required this.trailing,
    required this.tall,
    required this.child,
    this.side = false,
    this.heightFactor,
  });
  final String title;
  final String? subtitle;
  final String? Function(BuildContext)? subtitleBuilder;
  final Widget? trailing;
  final bool tall;
  final Widget child;

  /// 平板横屏的右侧面板：占满高度，只圆左侧两角，不显示拖动把手。
  final bool side;

  /// 竖屏最高占屏比例；内容更长时在抽屉内滚动。
  final double? heightFactor;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final mq = MediaQuery.of(context);
    final keyboard = tall ? mq.viewInsets.bottom : 0.0;
    final compact = keyboard > 0 && mq.size.height - keyboard < 280;
    final heightFactor = useLandscapeLayout(context)
        ? .86
        : (this.heightFactor ?? (tall ? .6 : .86));
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: side
              ? mq.padding.top + 12
              : compact
              ? 6
              : 10,
        ),
        if (!side && c.springChime)
          const Center(child: SpringArt('knot', width: 36, height: 19))
        else if (!side)
          Center(
            child: Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: c.hair,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        if (!compact)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 19,
                          height: 26 / 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.2,
                          color: c.fg,
                        ),
                      ),
                      if ((subtitleBuilder?.call(context) ?? subtitle)
                          case final s?)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            s,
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
                ?trailing,
              ],
            ),
          ),
        // 空间不够时可滚动，不会溢出。
        Flexible(child: tall ? child : SingleChildScrollView(child: child)),
      ],
    );
    final surface = c.springChime
        ? c.surface
        : c.isDark
        ? const Color(0xFF1D1D23)
        : const Color(0xFFFFFFFF);
    if (side) {
      const left = BorderRadius.horizontal(left: Radius.circular(22));
      return DecoratedBox(
        decoration: BoxDecoration(color: surface, borderRadius: left),
        child: ClipRRect(
          borderRadius: left,
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard + mq.padding.bottom + 10),
            child: body,
          ),
        ),
      );
    }
    // 贴底、通栏，只圆上方两角；底部让出系统手势区。
    const top = BorderRadius.vertical(top: Radius.circular(26));
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * heightFactor),
        child: DecoratedBox(
          decoration: BoxDecoration(color: surface, borderRadius: top),
          child: ClipRRect(
            borderRadius: top,
            child: Padding(
              padding: EdgeInsets.only(bottom: mq.padding.bottom + 10),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}

/// 抽屉里的分组小标题。
class SheetLabel extends StatelessWidget {
  const SheetLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        letterSpacing: .3,
        color: EchoColors.of(context).fg3,
      ),
    ),
  );
}
