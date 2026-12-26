import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/app/tablet_player_bar.dart';
import 'package:echo_mobile/app/tablet_sidebar.dart';
import 'package:echo_mobile/features/history/history_page.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/output_badge.dart';
import 'package:echo_mobile/features/player/player_landscape.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final firstTrack = SampleLibrary().tracksOf(SampleLibrary.device).first.title;

  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
  }

  testWidgets('平板横屏用侧栏和底部播放栏，旋回手机尺寸恢复底栏', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await tester.pumpWidget(const EchoApp(preview: true));
    await step(tester);
    final sidebar = find.byType(TabletSidebar);
    final bar = find.byType(TabletPlayerBar);
    expect(sidebar, findsOneWidget);
    expect(bar, findsOneWidget);
    expect(find.byType(EchoNavBar), findsNothing);
    expect(find.byType(MiniPlayer), findsNothing);
    final side = tester.getRect(sidebar);
    expect(side.left, 0);
    expect(side.bottom, lessThanOrEqualTo(tester.getRect(bar).top));
    expect(tester.getRect(bar).width, 1280);
    void checkOutput(Finder parent) {
      final badge = find.descendant(
        of: parent,
        matching: find.byType(OutputBadge),
      );
      final output = tester.widget<OutputBadge>(badge);
      expect(output.label, 'USB DAC');
      expect(output.usb, isTrue);
      expect(badge.hitTestable(), findsOneWidget);
    }

    checkOutput(bar);

    await tester.tap(find.descendant(of: sidebar, matching: find.text('曲库')));
    await step(tester);
    expect(find.text(firstTrack), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(firstTrack)).dx,
      greaterThan(side.right),
    );

    // 侧栏的附加入口推到首页栈里，返回后高亮回到首页。
    await tester.tap(find.descendant(of: sidebar, matching: find.text('听歌记录')));
    await step(tester);
    await step(tester);
    expect(find.byType(HistoryPage), findsOneWidget);
    Navigator.of(tester.element(find.byType(HistoryPage))).pop();
    await step(tester);
    expect(find.byType(HistoryPage), findsNothing);

    await tester.tapAt(tester.getTopLeft(bar) + const Offset(60, 38));
    await step(tester);
    final split = find.byType(PlayerLandscape);
    expect(split, findsOneWidget);
    final artwork = find.descendant(
      of: split,
      matching: find.byWidgetPredicate(
        (w) =>
            w is SizedBox &&
            w.width != null &&
            w.width!.isFinite &&
            w.width == w.height &&
            w.width! > 300,
      ),
    );
    expect(artwork, findsOneWidget);

    Navigator.of(tester.element(split)).pop();
    await step(tester);
    tester.view.physicalSize = const Size(780, 360);
    await step(tester);
    expect(find.byType(TabletSidebar), findsNothing);
    expect(find.byType(TabletPlayerBar), findsNothing);
    checkOutput(find.byType(MiniPlayer));
    expect(
      tester.getCenter(find.byType(EchoNavBar)).dy,
      closeTo(tester.getCenter(find.byType(MiniPlayer)).dy, 1),
    );
  });
}
