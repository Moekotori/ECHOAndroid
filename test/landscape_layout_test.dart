import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/features/library/album_tile.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_page.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_page.dart';
import 'package:echo_mobile/features/player/phosphor_player.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/metro_player.dart';
import 'package:echo_mobile/features/player/player_landscape.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 样例本机曲库按标题排序后的第一行，曲目页第一屏一定能看到。
  final firstTrack = SampleLibrary().tracksOf(SampleLibrary.device).first.title;

  testWidgets('旋转保留播放页、曲目、进度和竖屏歌词页', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
    }

    final settings = SettingsController();
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    await tester.tap(find.byType(MiniPlayer));
    await step();
    await tester.drag(find.byType(PageView), const Offset(-320, 0));
    await step();
    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    if (player.playing) player.toggle();
    final track = player.track;
    final position = player.position;
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);

    tester.view.physicalSize = const Size(640, 320);
    tester.view.viewPadding = const FakeViewPadding(left: 32, bottom: 12);
    tester.view.padding = tester.view.viewPadding;
    await step();
    final split = find.byType(PlayerLandscape);
    expect(split, findsOneWidget);
    expect(
      find.descendant(of: split, matching: find.byType(LyricsView)),
      findsOneWidget,
    );
    expect(tester.getTopLeft(split).dx, greaterThanOrEqualTo(32));
    final queue = find.descendant(
      of: split,
      matching: find.bySemanticsLabel('播放队列'),
    );
    await tester.tap(queue);
    await step();
    expect(find.text('接下来'), findsOneWidget);
    Navigator.of(tester.element(find.text('接下来'))).pop();
    await step();

    for (final (style, page) in [
      ('地铁线路', MetroPlayer),
      ('终端', PhosphorPlayer),
      ('Terminal Code', TerminalLyricsPage),
      ('消息', ChatLyricsPage),
      ('流光', PlayerLandscape),
    ]) {
      settings.set(LyricsAppearance.styleKey, style);
      await step();
      expect(find.byType(page), findsOneWidget);
    }
    expect(player.track, track);
    expect(player.position, position);

    tester.view.physicalSize = const Size(360, 780);
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    await step();
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
  });

  testWidgets('横屏底栏避开边缘并让出输入法空间', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(780, 360);
    tester.view.viewPadding = const FakeViewPadding(right: 38);
    tester.view.padding = tester.view.viewPadding;
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump(const Duration(milliseconds: 750));
    final nav = find.byType(EchoNavBar);
    expect(
      tester.getCenter(nav).dy,
      closeTo(tester.getCenter(find.byType(MiniPlayer)).dy, 1),
    );
    expect(tester.getTopRight(nav).dx, lessThan(742));
    await tester.tap(find.bySemanticsLabel('曲库'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text(firstTrack), findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    expect(nav, findsNothing);
    tester.view.resetViewInsets();
    await tester.pump();
    expect(nav, findsOneWidget);
    expect(find.text(firstTrack), findsOneWidget);
    await tester.tap(find.text('专辑'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    final album = find.byType(AlbumTile);
    expect(album, findsWidgets);
    final grid = find.ancestor(
      of: album.first,
      matching: find.byType(SliverGrid),
    );
    expect(
      tester.widget<SliverGrid>(grid).gridDelegate,
      isA<SliverGridDelegateWithMaxCrossAxisExtent>(),
    );

    await tester.tap(find.bySemanticsLabel('互联'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    final outputTitle = find.text('播放到');
    expect(outputTitle, findsOneWidget);
    expect(tester.getTopLeft(outputTitle).dx, greaterThan(350));
    await tester.tap(find.bySemanticsLabel('添加'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    final address = find.byType(EditableText);
    expect(address, findsOneWidget);
    await tester.enterText(address, '192.168.1.20:26789');
    tester.view.viewInsets = const FakeViewPadding(bottom: 205);
    await tester.pump();
    final submit = find.descendant(
      of: find.byKey(const ValueKey('actions')),
      matching: find.text(tester.element(address).l10n.connect),
    );
    await tester.ensureVisible(submit);
    await tester.pump();
    expect(submit.hitTestable(), findsOneWidget);
    expect(
      tester.widget<EditableText>(address).controller.text,
      '192.168.1.20:26789',
    );

    Navigator.of(tester.element(address)).pop();
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
