import 'package:echo_mobile/app/echo_app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式：曲库专辑格 → 专辑页 → 播放 → 同艺人专辑 → 返回。
/// 播放中的动画一直在跑，所以用固定时长 pump。点击前把目标跳到屏幕中部，
/// 避开迷你条与导航，也不留惯性滚动吞掉点击。
Future<void> centerOn(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: .4);
  await tester.pump(const Duration(milliseconds: 100));
}

/// 推入的页面首帧离屏测量共享元素，所以先推进一帧再走完转场。
Future<void> settleRoute(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('专辑格打开专辑页，播放整张并能跳到同艺人专辑', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('曲库'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('专辑'));
    await tester.pump(const Duration(seconds: 1));

    await tester.scrollUntilVisible(
      find.text('In Rainbows'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await centerOn(tester, find.text('In Rainbows'));
    await tester.tap(find.text('In Rainbows'));
    await settleRoute(tester);

    expect(find.text('2007 · 10 首 · 43 分钟'), findsOneWidget);
    expect(find.text('15 Step'), findsOneWidget);

    await tester.tap(find.text('播放'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('15 Step'), findsNWidgets(2)); // 曲目行与迷你条

    final page = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.text('存于本机'), 300, scrollable: page);
    await tester.scrollUntilVisible(find.text('Kid A'), 300, scrollable: page);
    expect(find.text('Radiohead 的其他专辑'), findsOneWidget);
    await centerOn(tester, find.text('Kid A').last);
    await tester.tap(find.text('Kid A').last);
    await settleRoute(tester);
    expect(find.text('2000 · 1 首 · 5 分钟'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('返回').last);
    await settleRoute(tester);
    expect(find.text('2000 · 1 首 · 5 分钟'), findsNothing);
    expect(find.text('Radiohead 的其他专辑'), findsOneWidget); // 回到原位置
  });
}
