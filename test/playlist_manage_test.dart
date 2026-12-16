import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/library/device_playlist_order_page.dart';
import 'package:echo_mobile/features/library/playlist.dart';
import 'package:echo_mobile/features/library/playlist_page.dart';
import 'package:echo_mobile/features/library/playlists_grid.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('样例曲库：移除、排序、重命名、删除，改过的歌单排到最近修改', () async {
    final library = SampleLibrary();
    const device = SampleLibrary.device;
    var changes = 0;
    library.playlistChanges.addListener(() => changes++);
    Playlist? named(String id) =>
        library.playlistsOf(device).where((list) => list.id == id).firstOrNull;

    // 传入的是改动前读到的那份，后续操作仍按 ID 落到最新的歌单上。
    final rain = named('rain')!;
    final [a, b, c, d] = rain.tracks;
    expect(await library.removeFromPlaylist(device, rain, [b]), 1);
    expect(await library.removeFromPlaylist(device, rain, [b]), 0);
    expect(named('rain')!.tracks, [a, c, d]);
    await library.movePlaylistTrack(device, rain, 0, 2);
    expect(named('rain')!.tracks, [c, d, a]);
    await library.renamePlaylist(device, rain, '下雨');
    expect(named('rain')!.name, '下雨');
    expect(named('rain')!.tracks, [c, d, a]);
    expect(library.playlistsOf(device)[1].id, 'rain');
    expect(changes, 3);

    await library.deletePlaylist(device, rain);
    expect(named('rain'), isNull);
    expect(changes, 4);
    await expectLater(
      library.renamePlaylist(device, rain, '没了'),
      throwsStateError,
    );

    final favorites = library.playlistsOf(device).first;
    await expectLater(
      library.deletePlaylist(device, favorites),
      throwsStateError,
    );
    final pcList = library.playlistsOf(SampleLibrary.pc).first;
    await expectLater(
      library.removeFromPlaylist(SampleLibrary.pc, pcList, pcList.tracks),
      throwsStateError,
    );
  });

  group('样例应用', () {
    late WidgetTester t;

    // 一层收起后才弹出下一层，多推几帧让两段动画都走完。
    Future<void> step() async {
      for (var i = 0; i < 3; i++) {
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> tap(Finder target) async {
      await t.tap(target);
      await step();
    }

    Future<void> openPlaylists(WidgetTester tester) async {
      t = tester;
      await tester.binding.setSurfaceSize(const Size(390, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.localesTestValue = const [Locale('zh')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(const EchoApp(preview: true));
      // 首页稍后会多出一个同名入口，底栏的「曲库」要趁早点。
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tap(find.bySemanticsLabel('曲库'));
      await tap(find.text('歌单'));
    }

    List<Playlist> grid() =>
        t.widget<PlaylistsGrid>(find.byType(PlaylistsGrid)).playlists;

    List<Track> inPage() => [
      for (final row in t.widgetList<TrackTile>(
        find.descendant(
          of: find.byType(PlaylistPage),
          matching: find.byType(TrackTile),
        ),
      ))
        row.track,
    ];

    final more = find.byIcon(Icons.more_horiz_rounded);

    testWidgets('歌单页「更多」：重命名、移除、排序、删除', (tester) async {
      await openPlaylists(tester);
      // 曲目列表按需构建，挑一个四首歌、一屏放得下的歌单来核对顺序。
      await tester.dragUntilVisible(
        find.text('雨天'),
        find.byType(CustomScrollView),
        const Offset(0, -200),
      );
      await step();
      await tap(find.text('雨天'));
      final before = inPage();
      expect(before, hasLength(4));

      await tap(more);
      // 样例没有多选和导出，其余与本机歌单相同。
      expect(find.text('添加歌曲'), findsOneWidget);
      expect(find.text('调整歌曲顺序'), findsOneWidget);
      expect(find.text('选择歌曲'), findsNothing);
      expect(find.textContaining('M3U'), findsNothing);
      await tap(find.text('重命名'));
      await tester.enterText(find.byType(TextField), '下雨');
      await step();
      await tap(find.text('保存'));
      expect(find.text('下雨'), findsWidgets);
      expect(find.text('雨天'), findsNothing);

      await tap(
        find
            .descendant(
              of: find.byType(PlaylistPage),
              matching: find.bySemanticsLabel('更多操作'),
            )
            .first,
      );
      await tap(find.text('从歌单移除'));
      expect(inPage(), before.skip(1));

      await tap(more);
      await tap(find.text('调整歌曲顺序'));
      final list = tester.widget<ReorderableListView>(
        find.descendant(
          of: find.byType(PlaylistOrderPage),
          matching: find.byType(ReorderableListView),
        ),
      );
      list.onReorderItem!(0, 2);
      await step();
      await tap(find.byType(BackButton));
      final [first, second, third] = before.skip(1).toList();
      expect(inPage(), [second, third, first]);

      await tap(more);
      await tap(find.text('删除歌单'));
      await tap(find.text('删除歌单'));
      expect(find.byType(PlaylistPage), findsNothing);
      expect(grid().map((list) => list.name), isNot(contains('下雨')));
    });

    testWidgets('歌单网格长按：只给重命名和删除，「我喜欢」不弹', (tester) async {
      await openPlaylists(tester);
      final hold = tester
          .widget<PlaylistsGrid>(find.byType(PlaylistsGrid))
          .onHold!;
      expect(hold(grid().first), isNull);
      expect(hold(grid()[1]), isNotNull);

      await tester.longPress(find.text('深夜开车'));
      await step();
      expect(find.text('添加歌曲'), findsNothing);
      expect(find.text('调整歌曲顺序'), findsNothing);
      await tap(find.text('重命名'));
      await tester.enterText(find.byType(TextField), '夜车');
      await step();
      await tap(find.text('保存'));
      expect(grid()[1].name, '夜车');

      await tester.longPress(find.text('夜车'));
      await step();
      await tap(find.text('删除歌单'));
      await tap(find.text('取消'));
      expect(grid()[1].name, '夜车');

      await tester.longPress(find.text('夜车'));
      await step();
      await tap(find.text('删除歌单'));
      await tap(find.text('删除歌单'));
      expect(grid().map((list) => list.name), isNot(contains('夜车')));
    });

    testWidgets('电脑歌单只读：没有「更多」，曲目菜单没有移除', (tester) async {
      await openPlaylists(tester);
      await tap(find.textContaining('MyGO'));
      final hold = tester
          .widget<PlaylistsGrid>(find.byType(PlaylistsGrid))
          .onHold!;
      expect(grid().map(hold), everyElement(isNull));
      await tap(find.text('书房爵士'));
      expect(find.byType(PlaylistPage), findsOneWidget);
      expect(more, findsNothing);
      await tap(
        find
            .descendant(
              of: find.byType(PlaylistPage),
              matching: find.bySemanticsLabel('更多操作'),
            )
            .first,
      );
      expect(find.text('从歌单移除'), findsNothing);
    });
  });
}
