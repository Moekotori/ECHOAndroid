import 'package:material_ui/material_ui.dart';

import 'adaptive_layout.dart';
import 'colors.dart';
import 'spring_chime/art.dart';
import 'glass.dart';
import 'motion.dart';
import 'rise_swap.dart';
import 'sheet_pull.dart';

/// 贴住屏幕底边、两侧铺满的弹层，选项弹层和时间弹层共用同一套出入场和外框。
Future<T?> showEchoSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final c = EchoColors.of(context);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: echoSheetConstraints,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    barrierColor: c.isDark ? const Color(0x85000000) : const Color(0x4D14141E),
    sheetAnimationStyle: sheetMotion(context),
    builder: (context) => SheetPullDown(child: builder(context)),
  );
}

/// 底部弹层统一的出入场节奏。自带外观的弹层直接调用 `showModalBottomSheet`
/// 时也传这个，保持同一种手感并跟随「减弱动画」设置。
AnimationStyle sheetMotion(BuildContext context) => AnimationStyle(
  duration: Motion.of(context, const Duration(milliseconds: 440)),
  reverseDuration: Motion.of(context, const Duration(milliseconds: 260)),
  curve: Motion.emphasized,
  reverseCurve: Motion.exit,
);

/// 弹层关上（`pop`）就会交回结果，此时它还在往下退。要在弹层后面播的动画
/// （例如列表里那一行收起）先等它退完，不然动画被弹层挡住。
Future<void> afterSheetCloses(BuildContext context) =>
    Future.delayed(sheetMotion(context).reverseDuration ?? Duration.zero);

const _radius = 30.0;

/// 弹层外框：拖动把手、标题、可选说明，下面接内容。
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    super.key,
    required this.title,
    this.note,
    this.leading,
    this.action,
    this.footer,
    this.compact = false,
    required this.children,
  });

  final String title;
  final String? note;

  /// 标题左侧的小图，例如歌单封面。有它时标题只占一行，说明排在标题下面，
  /// 头部和内容之间加一条细线。
  final Widget? leading;

  /// 标题行右侧的小按钮，例如「新建」。
  final Widget? action;

  /// 输入弹层固定底部操作，内容独立滚动。高度不足时省去标题和拖动条。
  final bool compact;
  final Widget? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    // 弹层贴满屏幕两侧和底边，只露出上方两个圆角。玻璃面只支持四角同半径，
    // 所以把整块面板往下推出一个半径，下方两个圆角落在屏幕外。
    return Transform.translate(
      offset: Offset(0, compact ? 0 : _radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D000000),
              blurRadius: 40,
              offset: Offset(0, -8),
            ),
          ],
        ),
        // 处在自定义背景里时弹层是磨砂面，透出下面的壁纸。
        child: GlassCard(
          radius: _radius,
          color: c.springChime
              ? c.surface
              : c.isDark
              ? const Color(0xFF1D1D23)
              : const Color(0xFFFFFFFF),
          clip: true,
          child: Padding(
            padding: EdgeInsets.only(
              top: compact ? 6 : 10,
              bottom: pad.bottom + (compact ? 4 : 12 + _radius),
            ),
            child: _SheetBody(
              footer: footer,
              children: [
                if (!compact) ...[
                  if (c.springChime)
                    const Center(
                      child: SpringArt('paper-knot', width: 84, height: 18),
                    )
                  else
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
                  const SizedBox(height: 14),
                  if (leading case final leading?) ...[
                    Padding(
                      padding: EdgeInsets.only(
                        left: 20,
                        right: action == null ? 24 : 12,
                      ),
                      child: Row(
                        children: [
                          SizedBox.square(dimension: 46, child: leading),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RiseSwap(
                                  value: title,
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      height: 22 / 16,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -.1,
                                      color: c.fg,
                                    ),
                                  ),
                                ),
                                if (note case final note?)
                                  Text(
                                    note,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 18 / 12.5,
                                      color: c.fg2,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          ?action,
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      height: .5,
                      margin: const EdgeInsets.symmetric(horizontal: 20),
                      color: c.line,
                    ),
                    const SizedBox(height: 6),
                  ] else ...[
                    Padding(
                      padding: EdgeInsets.only(
                        left: 24,
                        right: action == null ? 24 : 12,
                      ),
                      child: Row(
                        children: [
                          // 同一弹层里换模式（例如进入导出）时标题升入替换。
                          Expanded(
                            child: RiseSwap(
                              value: title,
                              child: Text(
                                title,
                                style: TextStyle(
                                  fontSize: 17,
                                  height: 24 / 17,
                                  fontWeight: FontWeight.w600,
                                  color: c.fg,
                                ),
                              ),
                            ),
                          ),
                          ?action,
                        ],
                      ),
                    ),
                    if (note case final note?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                        child: Text(
                          note,
                          style: TextStyle(
                            fontSize: 13,
                            height: 18 / 13,
                            color: c.fg2,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                ],
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.children, required this.footer});
  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
    final actions = footer;
    if (actions == null) return body;
    return LayoutBuilder(
      builder: (context, box) {
        // 横屏弹出键盘或分屏时，给编辑区保留空间。切换尺寸时保持输入框和焦点。
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: SingleChildScrollView(primary: false, child: body)),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .55),
              child: SingleChildScrollView(primary: false, child: actions),
            ),
          ],
        );
      },
    );
  }
}
