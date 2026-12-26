import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/app_shell.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/home/hero_shelf.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式下首页 → 曲库 → 切歌的短流程。播放中的唱片和进度环一直在动，
/// 所以用固定时长 pump，而不是 pumpAndSettle。
void main() {
  // 样例本机曲库按标题排序后的第一行，曲目页第一屏一定能看到。
  final firstTrack = SampleLibrary().tracksOf(SampleLibrary.device).first.title;

  testWidgets('键盘快捷键默认关闭，开启后控制播放和导航', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await step();
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const EchoApp(preview: true));
    await step();

    final shell = tester.element(find.byType(AppShell));
    final settings = SettingsScope.read(shell);
    final player = PlayerScope.read(shell);
    final playing = player.playing;
    expect(settings.flag(keyboardShortcutsKey), isFalse);
    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, playing);

    await tester.tap(find.bySemanticsLabel('设置'));
    await step();
    await tester.tap(find.text('播放'));
    await step();

    Future<void> toggleShortcuts() async {
      final option = find.text('键盘快捷键');
      await tester.scrollUntilVisible(
        option,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await step();
      expect(option.hitTestable(), findsOneWidget);
      await tester.tap(option);
    }

    await toggleShortcuts();
    await step();
    expect(settings.flag(keyboardShortcutsKey), isTrue);

    await shortcut(LogicalKeyboardKey.slash);
    expect(find.text('Ctrl + Space'), findsOneWidget);
    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, playing);
    await tester.tap(find.text('完成'));
    await step();

    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, !playing);
    // 迷你栏中间可能是输出设备按钮，点歌名进入播放页。
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text(player.track!.title),
      ),
    );
    await step();
    expect(find.byType(PlayerPage), findsOneWidget);
    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, playing);
    Navigator.of(shell, rootNavigator: true).pop();
    await step();

    await shortcut(LogicalKeyboardKey.digit2);
    expect(find.text(firstTrack), findsOneWidget);
    await shortcut(LogicalKeyboardKey.keyF);
    await step();
    final search = find.byType(EditableText);
    expect(search, findsOneWidget);
    await tester.enterText(search, 'audio');
    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, playing);
    expect(search, findsOneWidget);
    Navigator.of(tester.element(search)).pop();
    await step();

    await shortcut(LogicalKeyboardKey.comma);
    await toggleShortcuts();
    await step();
    expect(settings.flag(keyboardShortcutsKey), isFalse);
    await shortcut(LogicalKeyboardKey.space);
    expect(player.playing, playing);
  });

  testWidgets('首页显示样例内容，曲库点歌后迷你条换歌', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(const EchoApp(preview: true));
    await step();
    expect(find.text('最近添加'), findsOneWidget);
    expect(find.text('MyGO'), findsNothing);
    expect(find.text('续听 · 来自 MyGO'), findsNothing);
    final cover = find
        .descendant(
          of: find.byType(HeroShelf),
          matching: find.byType(CoverImage),
        )
        .first;
    final size = tester.getSize(cover);
    expect(size.width, size.height);
    expect(find.text('南方姑娘'), findsWidgets);

    await tester.tap(find.bySemanticsLabel('曲库'));
    await step();
    expect(find.text(firstTrack), findsOneWidget);

    await tester.tap(find.text(firstTrack));
    await step();
    expect(find.text(firstTrack), findsNWidgets(2));

    // 互联中心启动即搜索局域网，找到上次连接的 MyGO 后自动连上。
    await tester.tap(find.bySemanticsLabel('互联'));
    await step();
    expect(find.text('Echo Link'), findsOneWidget);
    expect(find.text('MyGO'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('首页'));
    await step();
    expect(find.text('本机'), findsWidgets);
    expect(find.text('续听 · 来自 MyGO'), findsOneWidget);
    expect(find.text('接到手机'), findsNothing);
    await tester.tap(find.text('MyGO'));
    await step();
    expect(find.text('接到手机'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('曲库'));
    await step();
    await tester.tap(find.text('MyGO'));
    await step();
    expect(find.text('Blue in Green'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('互联'));
    await step();
    await tester.tap(find.bySemanticsLabel('设备选项'));
    await step();
    await tester.tap(find.text('断开连接'));
    await step();
    await tester.tap(find.bySemanticsLabel('首页'));
    await step();
    expect(find.text('今日 30 首'), findsOneWidget);
    expect(find.text('MyGO'), findsNothing);
    expect(find.text('接到手机'), findsNothing);
    await tester.tap(find.bySemanticsLabel('曲库'));
    await step();
    expect(find.text(firstTrack), findsWidgets);
    expect(find.text('Blue in Green'), findsNothing);
  });
}
