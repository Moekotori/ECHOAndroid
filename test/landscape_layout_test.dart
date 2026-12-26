import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/features/library/album_tile.dart';
import 'package:echo_mobile/features/library/artist_wall.dart';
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
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 样例本机曲库按标题排序后的第一行，曲目页第一屏一定能看到。
  final firstTrack = SampleLibrary().tracksOf(SampleLibrary.device).first.title;

  testWidgets('短屏大字保留线路方向、当前歌词、终端功能键和 USB 标签', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 18);
    tester.view.padding = tester.view.viewPadding;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 250));
    }

    final settings = SettingsController(
      initial: {'language': 'zh', LyricsAppearance.styleKey: '地铁线路'},
    );
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    if (player.playing) player.toggle();
    player.seek(const Duration(seconds: 19));
    await step();
    void readable(Finder label) {
      expect(label, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
      expect(tester.getSize(label).height, greaterThan(0));
    }

    final output = find.descendant(of: mini, matching: find.text('USB'));
    readable(output);
    await tester.tap(find.bySemanticsLabel('收起导航栏'));
    await step();
    readable(output);
    expect(output.hitTestable(), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('展开导航栏'));
    await step();
    await tester.tap(mini);
    await step();
    expect(find.byType(MetroPlayer), findsOneWidget);
    expect(find.text('本站'), findsOneWidget);
    final lyric = find.descendant(
      of: find.byType(MetroPlayer),
      matching: find.text('傍晚的风吹过站台'),
    );
    expect(lyric, findsOneWidget);
    expect(tester.getSize(lyric).height, greaterThan(0));
    expect(
      tester.getTopLeft(lyric).dy,
      greaterThan(tester.getBottomLeft(find.text('本站')).dy),
    );
    expect(
      tester.getBottomLeft(lyric).dy,
      lessThan(tester.getTopLeft(find.text('下一站')).dy),
    );
    expect(tester.takeException(), isNull);
    settings.set(LyricsAppearance.styleKey, '终端');
    await step();
    for (final label in ['Mode', 'Prev', 'Play', 'Next', 'Queue']) {
      readable(
        find.descendant(
          of: find.byType(PhosphorPlayer),
          matching: find.text(label),
        ),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('短屏大字从首页进入曲库，专辑和艺人网格容得下封面和两行文字', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 18);
    tester.view.padding = tester.view.viewPadding;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const EchoApp(preview: true));
    await step();
    await tester.tap(
      find.descendant(
        of: find.byType(EchoNavBar),
        matching: find.bySemanticsLabel('曲库'),
      ),
    );
    await step();
    for (final (tab, type, captionHeight) in [
      ('专辑', AlbumTile, AlbumTile.captionHeight),
      ('艺人', ArtistTile, ArtistTile.captionHeight),
    ]) {
      final label = find.text(tab);
      await tester.ensureVisible(label);
      await step();
      await tester.tap(label);
      await step();
      final tile = find.byType(type).first;
      await Scrollable.ensureVisible(tester.element(tile));
      await step();
      expect(tile.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(tile).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(MiniPlayer)).dy),
      );
      final size = tester.getSize(tile);
      // 135% 字号下，三列只够露出一个字的艺人名。
      expect(size.width, greaterThan(120));
      expect(
        size.height,
        greaterThanOrEqualTo(
          size.width + captionHeight(tester.element(tile)) - .01,
        ),
      );
    }
  });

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
