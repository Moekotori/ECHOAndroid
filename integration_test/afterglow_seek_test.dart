import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/single_pointer_guard.dart';
import 'package:echo_mobile/features/lyrics/jizura/jizura_page.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Afterglow 在 Android WebView 画面上拖进度，取消、第二指和切歌不跳转', (
    tester,
  ) async {
    final settings = SettingsController(
      initial: {
        'language': 'zh',
        'haptics': false,
        LyricsAppearance.styleKey: 'Afterglow',
      },
    );
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await tester.pump(const Duration(milliseconds: 750));
    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    if (player.playing) player.toggle();
    player.seek(const Duration(seconds: 19));
    await tester.tap(mini);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    final page = find.byType(JizuraLyricsPage);
    final progress = find.descendant(
      of: page,
      matching: find.byType(SinglePointerGuard),
    );
    final web = find.descendant(of: page, matching: find.byType(WebViewWidget));
    final browser = tester
        .widget<WebViewWidget>(web)
        .platform
        .params
        .controller;
    final elapsed = Stopwatch()..start();
    bool ready = false;
    while (!ready && elapsed.elapsed < const Duration(seconds: 8)) {
      await tester.pump(const Duration(milliseconds: 100));
      final state = await browser.runJavaScriptReturningResult(
        "!!(window.echo && typeof echo.clock === 'function' && "
        "document.getElementById('cv')?.height > 150)",
      );
      ready = state.toString() == 'true';
    }
    expect(ready, isTrue, reason: 'Afterglow 本地宿主页和引擎已载入');
    expect(tester.widget<JizuraLyricsPage>(page).lines, isNotEmpty);
    final rect = tester.getRect(progress);
    Future<TestGesture> begin() async {
      final gesture = await tester.startGesture(
        rect.centerLeft + Offset(rect.width * .1, 0),
      );
      await gesture.moveBy(Offset(rect.width * .35, 0));
      await tester.pump();
      await gesture.moveBy(Offset(rect.width * .3, 0));
      await tester.pump();
      return gesture;
    }

    final original = player.position;
    final early = await tester.startGesture(rect.center);
    final extra = await tester.startGesture(rect.center - const Offset(0, 50));
    await extra.up();
    await early.moveBy(const Offset(70, 0));
    await early.up();
    await tester.pump();
    expect(player.position, original);
    await (await begin()).cancel();
    await tester.pump();
    expect(player.position, original);
    final first = await begin();
    final second = await tester.startGesture(rect.center);
    await second.up();
    await first.up();
    await tester.pump();
    expect(player.position, original);

    await (await begin()).up();
    await tester.pump(const Duration(milliseconds: 180));
    expect(player.progress, closeTo(.75, .02));
    await tester.tap(progress);
    await tester.pump(const Duration(milliseconds: 180));
    expect(player.progress, closeTo(.5, .02));

    final previous = player.track!.id;
    final stale = await begin();
    player.next();
    if (player.playing) player.toggle();
    player.seek(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 480));
    expect(player.track!.id, isNot(previous));
    await stale.up();
    await tester.pump();
    expect(player.position, const Duration(seconds: 2));

    final same = player.track!;
    player.play(same, queue: [same, same]);
    if (player.playing) player.toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final repeated = await begin();
    player.next();
    if (player.playing) player.toggle();
    player.seek(const Duration(seconds: 1));
    await tester.pump();
    expect(player.sampleQueueIndex, 1);
    expect(player.track!.id, same.id);
    await repeated.up();
    await tester.pump();
    expect(player.position, const Duration(seconds: 1));
    await tester.tap(progress);
    await tester.pump();
    expect(player.progress, closeTo(.5, .02));
  });
}
