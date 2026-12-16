import 'package:echo_mobile/app/echo_app.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式：曲目「更多」→ 下一首播放进队列；展开曲目信息；前往专辑推入专辑页。
void main() {
  Future<void> openLibrary(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('曲库'));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('曲目菜单：下一首播放、曲目信息与前往专辑', (tester) async {
    await openLibrary(tester);

    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('下一首播放'), findsOneWidget);
    expect(find.text('加入播放队列'), findsOneWidget);
    expect(find.text('前往专辑'), findsOneWidget);

    final trackInfo = find.text('曲目信息');
    await tester.ensureVisible(trackInfo);
    await tester.tap(trackInfo);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('格式'), findsOneWidget);

    await tester.ensureVisible(find.text('下一首播放'));
    await tester.tap(find.text('下一首播放'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('下一首播放'), findsNothing);

    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.ensureVisible(find.text('前往专辑'));
    await tester.tap(find.text('前往专辑'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(' 首 · '), findsWidgets);
  });
}
