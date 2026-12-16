import 'package:echo_mobile/design/presence.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _rows(List<String> ids) => MaterialApp(
  home: Scaffold(
    body: AnimatedRows(
      children: [
        for (final id in ids)
          SizedBox(key: ValueKey(id), height: 40, child: Text(id)),
      ],
    ),
  ),
);

double _height(WidgetTester tester, String id) =>
    tester.getSize(find.byType(Presence).at(_index(tester, id))).height;

int _index(WidgetTester tester, String id) => tester
    .widgetList<Presence>(find.byType(Presence))
    .toList()
    .indexWhere((p) => p.key == ValueKey(id));

void main() {
  testWidgets('removed rows collapse in place, added rows expand', (
    tester,
  ) async {
    await tester.pumpWidget(_rows(['a', 'b', 'c']));
    expect(_height(tester, 'b'), 40);

    await tester.pumpWidget(_rows(['a', 'c']));
    // 离开的行仍在原位，正在收起。
    expect(find.text('b'), findsOneWidget);
    expect(_index(tester, 'b'), 1);
    await tester.pump(const Duration(milliseconds: 120));
    expect(_height(tester, 'b'), inExclusiveRange(0, 40));
    await tester.pumpAndSettle();
    expect(find.text('b'), findsNothing);

    await tester.pumpWidget(_rows(['a', 'd', 'c']));
    expect(_index(tester, 'd'), 1);
    expect(_height(tester, 'd'), 0);
    await tester.pumpAndSettle();
    expect(_height(tester, 'd'), 40);
  });

  testWidgets('a row that returns while leaving expands again', (tester) async {
    await tester.pumpWidget(_rows(['a', 'b']));
    await tester.pumpWidget(_rows(['a']));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_rows(['a', 'b']));
    await tester.pumpAndSettle();
    expect(find.text('b'), findsOneWidget);
    expect(_height(tester, 'b'), 40);
  });

  testWidgets('presence reports when it has finished hiding', (tester) async {
    var hidden = 0;
    Widget build(bool visible) => MaterialApp(
      home: Presence(
        visible: visible,
        onHidden: () => hidden++,
        child: const SizedBox(height: 40),
      ),
    );
    await tester.pumpWidget(build(true));
    await tester.pumpWidget(build(false));
    expect(hidden, 0);
    await tester.pumpAndSettle();
    expect(hidden, 1);
  });

  group('FixedRowLeave', () {
    Future<FixedRowLeave> pumpList(
      WidgetTester tester,
      List<String> ids,
    ) async {
      late FixedRowLeave leave;
      await tester.pumpWidget(
        MaterialApp(
          home: _LeaveHost(ids: ids, onLeave: (l) => leave = l),
        ),
      );
      return leave;
    }

    testWidgets('collapses the row first, then commits', (tester) async {
      final leave = await pumpList(tester, ['a', 'b']);
      var committed = false;
      final context = tester.element(find.byType(_LeaveHost));
      final done = leave.remove(context, 'a', () async => committed = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(committed, isFalse);
      // 内容保持原高被裁切，下一行随行高收起往上移。
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('row-b'))).dy,
        lessThan(40),
      );
      await tester.pumpAndSettle();
      await done;
      expect(committed, isTrue);
      expect(leave.extentOf('a', 40), 0);
      leave.settle();
      expect(leave.key, isNull);
      expect(leave.extentOf('a', 40), 40);
    });

    testWidgets('a failed commit opens the row again', (tester) async {
      final leave = await pumpList(tester, ['a', 'b']);
      final context = tester.element(find.byType(_LeaveHost));
      final done = leave.remove(context, 'b', () async => false);
      await tester.pumpAndSettle();
      await done;
      expect(leave.key, isNull);
      expect(tester.getSize(find.byKey(const ValueKey('row-b'))).height, 40);
    });
  });
}

class _LeaveHost extends StatefulWidget {
  const _LeaveHost({required this.ids, required this.onLeave});
  final List<String> ids;
  final ValueChanged<FixedRowLeave> onLeave;

  @override
  State<_LeaveHost> createState() => _LeaveHostState();
}

class _LeaveHostState extends State<_LeaveHost>
    with SingleTickerProviderStateMixin {
  late final _leave = FixedRowLeave(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.onLeave(_leave);
  }

  @override
  void dispose() {
    _leave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      ListenableBuilder(
        listenable: _leave,
        builder: (context, _) => SliverVariedExtentList.builder(
          itemCount: widget.ids.length,
          itemExtentBuilder: (i, _) => _leave.extentOf(widget.ids[i], 40),
          itemBuilder: (context, i) => _leave.wrap(
            widget.ids[i],
            40,
            SizedBox(
              key: ValueKey('row-${widget.ids[i]}'),
              height: 40,
              child: Text(widget.ids[i]),
            ),
          ),
        ),
      ),
    ],
  );
}
