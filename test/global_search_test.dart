import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/equalizer/equalizer_page.dart';
import 'package:echo_mobile/features/home/side_menu.dart';
import 'package:echo_mobile/features/search/global_search_page.dart';
import 'package:echo_mobile/features/search/search_shortcut.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式（没有本机曲库）的全局搜索：从侧边菜单打开，搜功能和设置。
void main() {
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> openSearch(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await step(tester);
    await tester.tap(find.bySemanticsLabel('菜单'));
    await step(tester);
    await tester.tap(find.text('搜索设置和功能'));
    await step(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(find.byType(GlobalSearchPage), findsOneWidget);
    expect(find.text('搜索设置和功能'), findsOneWidget);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await step(tester);
  }

  test('功能入口按名称和中英文同义词匹配', () {
    final radio = SearchShortcut(
      label: '电台',
      icon: const IconData(0),
      keywords: const ['radio', 'fm'],
      onOpen: (_) {},
    );
    expect(radio.matches(['电台']), isTrue);
    expect(radio.matches(['radio']), isTrue);
    expect(radio.matches(['fm', 'radio']), isTrue);
    expect(radio.matches(['fm', '播客']), isFalse);
  });

  testWidgets('搜到设置项，点开直达对应设置页', (tester) async {
    await openSearch(tester);
    await type(tester, '均衡');
    expect(find.text('设置'), findsWidgets);
    await tester.tap(find.text('均衡器').first);
    await step(tester);
    expect(find.byType(EqualizerPage), findsOneWidget);

    // 返回回到搜索页，搜索词还在。
    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.byType(GlobalSearchPage), findsOneWidget);
    expect(find.text('均衡'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('功能入口：睡眠定时就地弹出，互联切到对应标签', (tester) async {
    await openSearch(tester);
    await type(tester, 'sleep');
    expect(find.text('功能'), findsOneWidget);
    await tester.tap(find.text('睡眠定时'));
    await step(tester);
    await tester.tap(find.text('30 分').last);
    await step(tester);
    await step(tester);
    expect(find.byType(GlobalSearchPage), findsOneWidget);

    await type(tester, '电脑');
    await tester.tap(find.text('互联').last);
    await step(tester);
    expect(find.byType(GlobalSearchPage), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('没有匹配时提示无结果', (tester) async {
    await openSearch(tester);
    await type(tester, 'zzqqxx');
    expect(find.text('功能'), findsNothing);
    expect(find.byType(GlobalSearchPage), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('重新打开全局搜索会恢复输入和结果', (tester) async {
    await openSearch(tester);
    await type(tester, '均衡');
    final search = find.byType(GlobalSearchPage);
    Navigator.of(tester.element(search)).pop();
    await step(tester);
    expect(search, findsNothing);

    await tester.tap(find.bySemanticsLabel('菜单'));
    await step(tester);
    await tester.tap(find.text('搜索设置和功能'));
    await step(tester);
    expect(search, findsOneWidget);
    expect(find.text('均衡'), findsOneWidget);
    expect(find.text('均衡器'), findsWidgets);
  });
}
