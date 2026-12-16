import 'package:echo_mobile/app/keyboard_dismiss.dart';
import 'package:echo_mobile/app/tab_reselect.dart';
import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/album_actions.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('再点当前标签：先回到标签首页，再滚回顶部', (tester) async {
    final tab = GlobalKey();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: KeyedSubtree(
          key: tab,
          child: Navigator(
            key: nav,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ListView(
                children: [
                  for (var i = 0; i < 80; i++)
                    SizedBox(height: 60, child: Text('row $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);

    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('child page')),
    );
    await tester.pumpAndSettle();
    reselectTab(tab.currentContext!);
    await tester.pumpAndSettle();
    expect(find.text('child page'), findsNothing);
    expect(find.text('row 0'), findsNothing);

    reselectTab(tab.currentContext!);
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsOneWidget);
  });

  testWidgets('曲目行长按默认打开更多，可改成别的操作', (tester) async {
    const track = Track(
      id: 't',
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      duration: Duration(minutes: 3),
      quality: AudioQuality.lossless('FLAC'),
      cover: CoverArt(1),
      indexKey: 'S',
    );
    var more = 0, select = 0;
    Widget tile({VoidCallback? onLongPress}) => MaterialApp(
      home: Scaffold(
        body: TrackTile(
          track: track,
          isCurrent: false,
          playing: false,
          onTap: () {},
          onMore: () => more++,
          onLongPress: onLongPress,
        ),
      ),
    );
    await tester.pumpWidget(tile());
    await tester.longPress(find.text('Song'));
    expect(more, 1);
    await tester.pumpWidget(tile(onLongPress: () => select++));
    await tester.longPress(find.text('Song'));
    expect((more, select), (1, 1));
  });

  testWidgets('手动翻歌词时不被下一句拽回，停手三秒后回到当前行', (tester) async {
    var now = Duration.zero;
    final lines = [
      for (var i = 0; i < 30; i++) LyricLine(Duration(seconds: i * 5), '第$i行'),
    ];
    final clock = LyricsClock(lines: lines, position: () => now);
    addTearDown(clock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(
            lines: lines,
            clock: clock,
            style: const AuroraLyrics(),
            surface: const LyricsSurface(
              ink: Color(0xFFFFFFFF),
              dim: Color(0xFFFFFFFF),
              accent: Color(0xFFFFB4A8),
            ),
            fontSize: 22,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    await tester.drag(find.text('第1行'), const Offset(0, -400));
    await tester.pumpAndSettle();
    final browsed = position.pixels;
    expect(browsed, greaterThan(100));

    now = const Duration(seconds: 5);
    clock.sync();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, browsed);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(browsed));
    expect(position.pixels, greaterThan(0));
  });

  testWidgets('拖动列表或点空白处收起键盘', (tester) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: KeyboardDismiss(
          child: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: field),
                const SizedBox(height: 80),
                Expanded(
                  child: ListView(
                    children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(height: 50, child: Text('row $i')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await tester.drag(find.text('row 2'), const Offset(0, -200));
    await tester.pump();
    expect(field.hasFocus, isFalse);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await tester.tapAt(
      tester.getCenter(find.byType(TextField)) + const Offset(0, 60),
    );
    await tester.pump();
    expect(field.hasFocus, isFalse);
  });

  testWidgets('弹层里的列表到顶后继续下拉：拉得近弹回，拉得远关闭', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showEchoSheet<void>(
              context,
              builder: (_) => SizedBox(
                height: 400,
                child: ListView(
                  children: [
                    for (var i = 0; i < 40; i++)
                      SizedBox(height: 50, child: Text('item $i')),
                  ],
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.text('item 0')).dy;

    // 先往下翻，再往回拉：列表先回到顶，弹层不动。
    await tester.drag(find.text('item 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.drag(find.text('item 8'), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('item 0'), findsOneWidget);
    expect(tester.getTopLeft(find.text('item 0')).dy, moreOrLessEquals(top));

    // 到顶后轻拉一点：跟手下移，松手弹回。
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('item 2')),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getTopLeft(find.text('item 0')).dy, greaterThan(top + 20));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('item 0')).dy, moreOrLessEquals(top));

    // 拉过阈值：关闭。
    await tester.drag(find.text('item 2'), const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(find.text('item 0'), findsNothing);
  });

  testWidgets('专辑长按：下一首播放整张专辑并保持顺序', (tester) async {
    final catalog = SampleLibrary();
    const source = SampleLibrary.device;
    final first = catalog.tracksOf(source).first;
    final album = Album(title: first.album, artist: first.artist, lead: first);
    final tracks = catalog.albumTracks(source, album);
    final current = catalog
        .tracksOf(source)
        .firstWhere((t) => t.album != first.album);
    final player = PlayerController(sampleLibrary: catalog.tracksOf(source));
    addTearDown(player.dispose);
    player.play(current);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: Scaffold(
              body: ToastHost(
                bottom: 0,
                child: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAlbumActions(
                      context,
                      catalog: catalog,
                      source: source,
                      album: album,
                    ),
                    child: const Text('hold'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('hold'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    final queue = player.sampleQueue;
    final at = queue.indexOf(current);
    expect(queue.sublist(at + 1, at + 1 + tracks.length), tracks);
    player.toggle();
  });
}
