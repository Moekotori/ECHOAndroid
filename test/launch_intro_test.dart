import 'package:echo_mobile/app/launch_intro.dart';
import 'package:echo_mobile/design/echo_wordmark.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app({bool enabled = true, bool reduced = false}) => MaterialApp(
  theme: echoTheme(Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(390, 844),
      disableAnimations: reduced,
    ),
    child: LaunchIntro(
      enabled: enabled,
      child: const Scaffold(body: Center(child: Text('home'))),
    ),
  ),
);

void main() {
  testWidgets('开场描出字标后让开，首页一直在底下且始终是同一个', (tester) async {
    await tester.pumpWidget(_app());
    final home = tester.element(find.text('home'));
    expect(find.byType(EchoWordmark), findsOneWidget);
    expect(TickerMode.valuesOf(home).enabled, isFalse);

    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(EchoWordmark), findsOneWidget);
    expect(TickerMode.valuesOf(home).enabled, isFalse);

    await tester.pump(const Duration(milliseconds: 330));
    expect(find.byType(EchoWordmark), findsOneWidget);
    expect(TickerMode.valuesOf(home).enabled, isTrue);

    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(EchoWordmark), findsNothing);
    expect(tester.element(find.text('home')), same(home));
  });

  testWidgets('点按直接扩散，比等完整段更早让开', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(const Offset(195, 300));
    // 剩下的只是回声扩散这一段（整段的三成），从下一帧开始计时。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pump();
    expect(find.byType(EchoWordmark), findsNothing);
  });

  testWidgets('关闭动画或不启用时直接是首页', (tester) async {
    await tester.pumpWidget(_app(reduced: true));
    expect(find.byType(EchoWordmark), findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(
      TickerMode.valuesOf(tester.element(find.text('home'))).enabled,
      isTrue,
    );

    await tester.pumpWidget(_app(enabled: false));
    expect(find.byType(EchoWordmark), findsNothing);
  });
}
