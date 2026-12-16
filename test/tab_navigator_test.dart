import 'package:echo_mobile/app/tab_navigator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('切标签只改显隐时不重建栈底页面', (tester) async {
    var builds = 0;
    final nav = TabNavigator(
      root: (_) {
        builds++;
        return const SizedBox();
      },
    );
    Widget host(bool visible) => Directionality(
      textDirection: TextDirection.ltr,
      child: TickerMode(enabled: visible, child: nav),
    );

    await tester.pumpWidget(host(true));
    final first = builds;
    expect(first, greaterThan(0));

    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    expect(builds, first);
  });

  testWidgets('调用方给新配置时栈底页面拿到新值', (tester) async {
    Widget host(String label) => Directionality(
      textDirection: TextDirection.ltr,
      child: TabNavigator(root: (_) => Text(label)),
    );

    await tester.pumpWidget(host('a'));
    expect(find.text('a'), findsOneWidget);
    await tester.pumpWidget(host('b'));
    expect(find.text('b'), findsOneWidget);
  });
}
