import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/library/playlist.dart';
import 'package:echo_mobile/features/library/playlist_page.dart';
import 'package:echo_mobile/features/library/playlist_track_picker.dart';
import 'package:echo_mobile/features/library/playlists_grid.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('样例曲库加歌：跳过已有的，歌单移到最近修改，我喜欢可加但不可编辑，电脑歌单不可加', () async {
    final library = SampleLibrary();
    const device = SampleLibrary.device;
    var changes = 0;
    library.playlistChanges.addListener(() => changes++);
    Playlist named(String id) =>
        library.playlistsOf(device).firstWhere((list) => list.id == id);

    final run = named('run');
    final had = run.tracks.length;
    final fresh = library.local.firstWhere((t) => !run.tracks.contains(t));
    expect(
      await library.addToPlaylist(device, run, [
        run.tracks.first,
        fresh,
        fresh,
      ]),
      1,
    );
    expect(named('run').tracks, [...run.tracks, fresh]);
    expect(named('run').tracks, hasLength(had + 1));
    expect(library.playlistsOf(device)[1].id, 'run');
    expect(changes, 1);

    expect(await library.addToPlaylist(device, named('run'), [fresh]), 0);
    expect(changes, 1);

    final favorites = library.playlistsOf(device).first;
    expect(library.canEdit(device, favorites), isFalse);
    final unliked = library.local.firstWhere(
      (t) => !favorites.tracks.contains(t),
    );
    expect(await library.addToPlaylist(device, favorites, [unliked]), 1);
    expect(library.playlistsOf(device).first.favorites, isTrue);
    expect(library.playlistsOf(device).first.tracks.last, unliked);
    expect(await library.addToPlaylist(device, favorites, [unliked]), 0);
    await expectLater(
      library.removeFromPlaylist(device, favorites, [unliked]),
      throwsStateError,
    );
    final pcList = library.playlistsOf(SampleLibrary.pc).first;
    expect(library.canEdit(SampleLibrary.pc, pcList), isFalse);
  });

  group('样例应用', () {
    late WidgetTester t;

    // 菜单收起后才弹出下一层，多推几帧让两段动画都走完。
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

    Future<void> openLibrary(WidgetTester tester) async {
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
    }

    List<Playlist> grid() =>
        t.widget<PlaylistsGrid>(find.byType(PlaylistsGrid)).playlists;

    testWidgets('曲目菜单把歌加入已有歌单，已包含的歌单置灰', (tester) async {
      await openLibrary(tester);
      final title = tester
          .widget<TrackTile>(find.byType(TrackTile).first)
          .track
          .title;

      Future<void> addToRun() async {
        await tap(find.bySemanticsLabel('更多操作').first);
        await tap(find.text('加入歌单'));
        await tap(find.text('跑步'));
      }

      await addToRun();
      expect(find.text('已加入歌单'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));

      await tap(find.bySemanticsLabel('更多操作').first);
      await tap(find.text('加入歌单'));
      // 已包含全部待加歌曲的歌单置灰，点了不关面板。
      expect(find.text('7 首 · 已加入'), findsOneWidget);
      await tap(find.text('跑步'));
      expect(find.text('跑步'), findsOneWidget);
      await tester.tapAt(const Offset(195, 40));
      await step();

      await tap(find.text('歌单'));
      final run = grid()[1];
      expect(run.name, '跑步');
      expect(run.tracks.last.title, title);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('曲目菜单里新建歌单并加入', (tester) async {
      await openLibrary(tester);
      final first = tester
          .widget<TrackTile>(find.byType(TrackTile).first)
          .track;
      await tap(find.bySemanticsLabel('更多操作').first);
      await tap(find.text('加入歌单'));
      await tap(find.text('新建歌单'));
      await tester.enterText(find.byType(TextField), '通勤');
      await step();
      await tap(find.text('创建'));
      expect(find.text('已加入歌单'), findsOneWidget);

      await tap(find.text('歌单'));
      expect(grid()[1].name, '通勤');
      expect(grid()[1].tracks, [first]);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('空歌单从曲库多选加歌，歌单页和网格都更新', (tester) async {
      await openLibrary(tester);
      await tap(find.text('歌单'));
      await tester.dragUntilVisible(
        find.text('待整理'),
        find.byType(CustomScrollView),
        const Offset(0, -200),
      );
      await step();
      await tap(find.text('待整理'));
      expect(find.byType(PlaylistPage), findsOneWidget);
      await tap(find.text('从曲库添加'));
      expect(find.byType(PlaylistTrackPicker), findsOneWidget);

      final rows = find.descendant(
        of: find.byType(PlaylistTrackPicker),
        matching: find.byType(TrackTile),
      );
      final picked = [
        tester.widget<TrackTile>(rows.at(1)).track,
        tester.widget<TrackTile>(rows.at(0)).track,
      ];
      await tap(rows.at(1));
      await tap(rows.at(0));
      await tap(find.text('加入 2 首'));
      expect(find.byType(PlaylistTrackPicker), findsNothing);
      expect(find.text('已加入 2 首'), findsOneWidget);

      // 按勾选顺序进歌单，空状态换成曲目列表。
      final inPage = find.descendant(
        of: find.byType(PlaylistPage),
        matching: find.byType(TrackTile),
      );
      expect(
        tester.widgetList<TrackTile>(inPage).map((row) => row.track),
        picked,
      );
      expect(find.text('从曲库添加'), findsNothing);

      await tap(find.bySemanticsLabel('返回'));
      expect(grid()[1].name, '待整理');
      expect(grid()[1].tracks, picked);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
