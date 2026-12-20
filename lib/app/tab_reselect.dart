import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/motion.dart';

/// Marks an inactive source that remains mounted in an IndexedStack.
class TabReselectBoundary extends StatelessWidget {
  const TabReselectBoundary({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 回到根页时逐层尊重编辑、保存等页面的返回限制。遇到限制就交还当前页处理。
bool popTabToRoot(NavigatorState nav) {
  var blocked = false;
  nav.popUntil((route) {
    if (route.isFirst) return true;
    blocked = route.popDisposition != RoutePopDisposition.pop;
    return blocked;
  });
  if (blocked) unawaited(nav.maybePop());
  return !blocked;
}

/// 再点一次当前底栏标签：标签内推了子页面就回到标签首页，已在首页就滚回顶部。
///
/// 只在 [tab] 这棵子树里找：最外层能后退的导航栈优先，其次是第一个滚动过的竖向列表。
void reselectTab(BuildContext tab) {
  NavigatorState? nav;
  ScrollPosition? scroll;
  void visit(Element e) {
    if (nav != null) return;
    final widget = e.widget;
    if (widget is Offstage && widget.offstage ||
        widget is TabReselectBoundary && !widget.active) {
      return;
    }
    if (e is StatefulElement) {
      final s = e.state;
      if (s is NavigatorState && s.canPop()) {
        nav = s;
        return;
      }
      if (scroll == null &&
          s is ScrollableState &&
          axisDirectionToAxis(s.axisDirection) == Axis.vertical &&
          s.position.hasContentDimensions &&
          s.position.maxScrollExtent > s.position.minScrollExtent) {
        scroll = s.position;
      }
    }
    e.visitChildElements(visit);
  }

  tab.visitChildElements(visit);
  if (nav case final nav?) {
    HapticFeedback.selectionClick();
    popTabToRoot(nav);
    return;
  }
  final position = scroll;
  if (position == null || position.pixels <= position.minScrollExtent) return;
  final top = position.minScrollExtent;
  final duration = Motion.of(tab, Motion.slow);
  if (duration == Duration.zero) {
    position.jumpTo(top);
    return;
  }
  // 离顶部很远时先跳到一屏以内再滑，长列表不至于滑上好几秒。
  final near = top + position.viewportDimension;
  if (position.pixels > top + position.viewportDimension * 3) {
    position.jumpTo(near);
  }
  position.animateTo(top, duration: duration, curve: Motion.emphasized);
}
