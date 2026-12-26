import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/equalizer/equalizer_page.dart';
import 'package:echo_mobile/features/home/home_greeting.dart';
import 'package:echo_mobile/features/home/side_menu.dart';
import 'package:echo_mobile/features/settings/settings_home_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式下首页侧边菜单：打开、就地切开关与选项、进入子页面、拖动收起。
/// 播放中的动画一直在走，所以用固定时长 pump。
void main() {
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await step(tester);
    await tester.tap(find.bySemanticsLabel('菜单'));
    await step(tester);
  }

  testWidgets('菜单列出常用入口，开关和选项就地生效', (tester) async {
    await openMenu(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    for (final label in ['USB 独占', '均衡器', '睡眠定时', '插件', '语言']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining(RegExp(r'^本机 [\d,]+ 首$')), findsOneWidget);

    // 睡眠定时在菜单上弹出选项，选完菜单仍开着并显示新值。
    await tester.tap(find.text('睡眠定时'));
    await step(tester);
    await tester.tap(find.text('15 分').last);
    await step(tester);
    await step(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(find.text('15 分'), findsOneWidget);

    // 换语言后菜单随即换成繁体。
    await tester.tap(find.text('语言'));
    await step(tester);
    await tester.tap(find.text('繁體中文').last);
    await step(tester);
    await step(tester);
    expect(find.text('語言'), findsOneWidget);
    expect(find.text('睡眠定時'), findsOneWidget);
    // 菜单打开时搜了一轮局域网，等样例连接走完。
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('进入均衡器时菜单收起，返回回到首页', (tester) async {
    await openMenu(tester);
    await tester.tap(find.text('均衡器'));
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(find.byType(EqualizerPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.byType(EqualizerPage), findsNothing);
    expect(find.bySemanticsLabel('菜单'), findsOneWidget);
  });

  testWidgets('向左拖动面板或按返回键收起菜单', (tester) async {
    await openMenu(tester);
    await tester.drag(find.text('均衡器'), const Offset(-260, 0));
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);

    await tester.tap(find.bySemanticsLabel('菜单'));
    await step(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);
  });

  testWidgets('侧栏拖过半程后被取消，打开和收起都回到起点', (tester) async {
    await openMenu(tester);
    Future<void> cancelDrag(
      Finder target,
      double dx, {
      bool multi = false,
    }) async {
      final finger = await tester.startGesture(tester.getCenter(target));
      for (var i = 0; i < 8; i++) {
        await finger.moveBy(Offset(dx, 0));
        await tester.pump(const Duration(milliseconds: 24));
      }
      if (multi) {
        final second = await tester.startGesture(const Offset(28, 280));
        await second.up();
        await finger.up();
      } else {
        await finger.cancel();
      }
      await step(tester);
      await step(tester);
    }

    await cancelDrag(find.text('均衡器').first, -26);
    expect(tester.getTopLeft(find.byType(SideMenu)).dx, 0);
    await cancelDrag(find.text('均衡器').first, -26, multi: true);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(tester.getTopLeft(find.byType(SideMenu)).dx, 0);
    await tester.binding.handlePopRoute();
    await step(tester);
    await cancelDrag(find.byType(HomeGreeting).first, 26);
    expect(find.byType(SideMenu), findsNothing);
    await cancelDrag(find.byType(HomeGreeting).first, 26, multi: true);
    expect(find.byType(SideMenu), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('在首页向右滑跟手拉出菜单，滑得不够就弹回', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await step(tester);
    final start = tester.getCenter(find.byType(HomeGreeting).first);

    // 拖动途中面板已跟着出来；松手后同一份菜单移进路由，不重建。
    final finger = await tester.startGesture(start);
    for (var i = 0; i < 8; i++) {
      await finger.moveBy(const Offset(25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(SideMenu), findsOneWidget);
    final preview = tester.state(find.byType(SideMenu));
    await finger.up();
    await step(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(tester.state(find.byType(SideMenu)), same(preview));
    expect(tester.getTopLeft(find.byType(SideMenu)).dx, 0);

    // 打开后照常能点、能按返回键收起。
    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);

    // 慢慢拖一小段就松手：面板滑回去，菜单不打开。
    final short = await tester.startGesture(start);
    for (var i = 0; i < 6; i++) {
      await short.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await short.up();
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(find.bySemanticsLabel('菜单'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('设备区搜到电脑后可点选切换，管理与设置切到对应标签', (tester) async {
    await openMenu(tester);
    Finder inMenu(String text) =>
        find.descendant(of: find.byType(SideMenu), matching: find.text(text));
    Finder rowOf(String name) =>
        find.ancestor(of: inMenu(name), matching: find.byType(Row));
    // 打开菜单时没连电脑就搜一轮；样例里上次用过的 MyGO 被发现后自动连上。
    for (var i = 0; i < 4; i++) {
      await step(tester);
    }
    expect(inMenu('MyGO'), findsOneWidget);
    expect(inMenu('已连接'), findsOneWidget);
    expect(
      find.descendant(of: rowOf('MyGO').last, matching: find.text('已连接')),
      findsOneWidget,
    );

    // 换到另一台可连接的电脑：原来那台退回可连接，顺序不变，只换右侧状态。
    final myGoTop = tester.getTopLeft(inMenu('MyGO')).dy;
    await tester.tap(inMenu('连接').first);
    for (var i = 0; i < 2; i++) {
      await step(tester);
    }
    expect(find.byType(SideMenu), findsOneWidget);
    expect(inMenu('已连接'), findsOneWidget);
    expect(
      find.descendant(of: rowOf('MyGO').last, matching: find.text('已连接')),
      findsNothing,
    );
    // MyGO 仍排在新连上的那台之上（只少了副标题，行没有挪位）。
    expect(tester.getTopLeft(inMenu('MyGO')).dy, lessThan(myGoTop + 10));
    expect(
      tester.getTopLeft(inMenu('MyGO')).dy,
      lessThan(tester.getTopLeft(inMenu('已连接')).dy),
    );

    await tester.tap(inMenu('设置'));
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(find.byType(SettingsHomePage), findsOneWidget);
  });
}
