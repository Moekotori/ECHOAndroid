import 'package:echo_mobile/features/library/list_jump.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _row = 64.0, _header = 100.0;

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

Widget _page({
  required ScrollController scroll,
  required GlobalKey list,
  required int count,
  int? current,
  Future<int?> Function()? reveal,
}) => Scaffold(
  body: Stack(
    children: [
      CustomScrollView(
        controller: scroll,
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: _header)),
          SliverFixedExtentList.builder(
            key: list,
            itemExtent: _row,
            itemCount: count,
            itemBuilder: (_, i) => Text('row $i'),
          ),
        ],
      ),
      Positioned(
        right: 14,
        bottom: 12,
        child: ListJumpButtons(
          scroll: scroll,
          list: list,
          itemExtent: _row,
          current: current,
          reveal: reveal,
        ),
      ),
    ],
  ),
);

void main() {
  Finder button(String label) => find.bySemanticsLabel(label);
  bool shown(WidgetTester tester, String label) =>
      tester.any(button(label)) &&
      tester
              .widget<IgnorePointer>(
                find
                    .ancestor(
                      of: button(label),
                      matching: find.byType(IgnorePointer),
                    )
                    .first,
              )
              .ignoring ==
          false;

  testWidgets('定位正在播放把视野外的曲目滚进来，下翻后可回到顶部', (tester) async {
    final scroll = ScrollController();
    final list = GlobalKey();
    await tester.pumpWidget(
      _app(_page(scroll: scroll, list: list, count: 200, current: 120)),
    );
    await tester.pumpAndSettle();
    expect(shown(tester, '定位正在播放'), isTrue);
    expect(find.bySemanticsLabel('回到顶部'), findsNothing);

    await tester.tap(button('定位正在播放'));
    await tester.pumpAndSettle();
    final row = tester.getRect(find.text('row 120'));
    final view = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(row.top, greaterThan(0));
    expect(row.bottom, lessThan(view));
    expect(find.bySemanticsLabel('定位正在播放'), findsNothing);

    expect(shown(tester, '回到顶部'), isTrue);
    await tester.tap(button('回到顶部'));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
  });

  testWidgets('分页列表先载入后面的页再定位', (tester) async {
    final scroll = ScrollController();
    final list = GlobalKey();
    var count = 50;
    late StateSetter update;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return _page(
              scroll: scroll,
              list: list,
              count: count,
              current: count > 150 ? 150 : null,
              reveal: count > 150
                  ? null
                  : () async {
                      update(() => count = 300);
                      return 150;
                    },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(shown(tester, '定位正在播放'), isTrue);
    await tester.tap(button('定位正在播放'));
    await tester.pumpAndSettle();
    expect(find.text("row 150"), findsOneWidget);
  });
}
