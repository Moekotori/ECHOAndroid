import 'package:echo_mobile/design/sort_motion.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 每项内容实际画在哪里：从它的图层往上累加偏移（重排位移只挪图层）。
/// 这一帧没画的项返回 null。
double? _paintedY(WidgetTester tester, String id) {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find
        .descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byType(RepaintBoundary),
        )
        .first,
  );
  Layer? layer = boundary.debugLayer;
  if (layer == null || !layer.attached) return null;
  var y = 0.0;
  for (; layer != null; layer = layer.parent) {
    if (layer is OffsetLayer) y += layer.offset.dy;
  }
  return y;
}

class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness>
    with SingleTickerProviderStateMixin {
  late final motion = SortMotion(vsync: this);
  var order = ['a', 'b', 'c', 'd'];

  void reorder(List<String> next) {
    motion.capture(context);
    setState(() => order = next);
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final id in order)
            SortSlot(
              key: ValueKey(id),
              motion: motion,
              id: id,
              child: const SizedBox(
                width: 100,
                height: 50,
                child: ColoredBox(color: Color(0xFF000000)),
              ),
            ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('items glide from their old slot to the new one', (tester) async {
    await tester.pumpWidget(const _Harness());
    final state = tester.state<_HarnessState>(find.byType(_Harness));
    expect(_paintedY(tester, 'a'), 0);
    expect(_paintedY(tester, 'd'), 150);

    state.reorder(['d', 'c', 'b', 'a']);
    await tester.pump();
    // 换上新顺序的第一帧仍画在旧位置，不跳。
    expect(_paintedY(tester, 'a'), closeTo(0, .5));
    expect(_paintedY(tester, 'd'), closeTo(150, .5));

    await tester.pump(const Duration(milliseconds: 120));
    expect(_paintedY(tester, 'a'), inExclusiveRange(0, 150));
    expect(_paintedY(tester, 'd'), inExclusiveRange(0, 150));

    await tester.pumpAndSettle();
    expect(_paintedY(tester, 'a'), 150);
    expect(_paintedY(tester, 'd'), 0);
  });

  testWidgets('new items fade in where they land', (tester) async {
    await tester.pumpWidget(const _Harness());
    final state = tester.state<_HarnessState>(find.byType(_Harness));

    state.reorder(['e', 'a', 'b']);
    await tester.pump();
    // 新项先不画，等滑动的项让出位置后再淡入。
    expect(_paintedY(tester, 'e'), isNull);
    expect(_paintedY(tester, 'a'), closeTo(0, .5));

    await tester.pumpAndSettle();
    expect(_paintedY(tester, 'e'), 0);
    expect(_paintedY(tester, 'a'), 50);
  });

  testWidgets('reduced motion swaps the order at once', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: _Harness(),
      ),
    );
    final state = tester.state<_HarnessState>(find.byType(_Harness));
    state.reorder(['d', 'c', 'b', 'a']);
    await tester.pump();
    expect(_paintedY(tester, 'a'), 150);
    expect(_paintedY(tester, 'd'), 0);
  });
}
