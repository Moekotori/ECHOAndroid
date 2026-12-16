import 'package:echo_mobile/design/echo_wordmark.dart';
import 'package:echo_mobile/design/echo_wordmark_touch.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('横坐标落在哪个字母：字距对半分，留白和声波归最近的字母', () {
    // 字高 40：E 宽 24、C 宽 38.4、H 宽 31.2、O 宽 40，字距 14.4。
    int at(double dx) => EchoWordmark.letterAt(40, dx);
    expect([at(-10), at(0), at(31)], [0, 0, 0]);
    expect([at(32), at(83)], [1, 1]);
    expect([at(85), at(129)], [2, 2]);
    expect([at(130), at(500)], [3, 3]);
  });

  testWidgets('按住字标滑过字母逐个给触感，停住和松手后动画都会停下', (tester) async {
    var clicks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') clicks++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: TouchableWordmark(color: Color(0xFF000000), height: 40),
        ),
      ),
    );
    final origin = tester.getTopLeft(find.byType(TouchableWordmark));

    final finger = await tester.startGesture(origin + const Offset(10, 20));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(clicks, 1);

    // 在同一个字母里挪动不算换字母。
    await finger.moveTo(origin + const Offset(20, 24));
    await tester.pumpAndSettle();
    expect(clicks, 1);

    await finger.moveTo(origin + const Offset(60, 20));
    await finger.moveTo(origin + const Offset(150, 20));
    await tester.pumpAndSettle();
    expect(clicks, 3);

    await finger.up();
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('入场还没画完时不响应触摸', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: TouchableWordmark(
            color: Color(0xFF000000),
            height: 40,
            enabled: false,
          ),
        ),
      ),
    );
    await tester.startGesture(tester.getCenter(find.byType(TouchableWordmark)));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
