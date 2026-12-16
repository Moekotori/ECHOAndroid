import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/library/playlists_grid.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('样例曲库只在本机新建歌单，新歌单排在「我喜欢」之后', () async {
    final library = SampleLibrary();
    expect(library.canCreatePlaylist(SampleLibrary.device), isTrue);
    expect(library.canCreatePlaylist(SampleLibrary.pc), isFalse);
    final created = await library.createPlaylist(SampleLibrary.device, '通勤');
    final lists = library.playlistsOf(SampleLibrary.device);
    expect(lists.first.favorites, isTrue);
    expect(lists[1], created);
    expect(created.tracks, isEmpty);
    await expectLater(
      library.createPlaylist(SampleLibrary.pc, '通勤'),
      throwsStateError,
    );
    expect(
      library.playlistsOf(SampleLibrary.pc).map((list) => list.name),
      isNot(contains('通勤')),
    );
  });

  testWidgets('歌单页：起名后新歌单出现在网格里，电脑来源没有新建格', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await step();
    }

    List<String> names() => [
      for (final list
          in tester.widget<PlaylistsGrid>(find.byType(PlaylistsGrid)).playlists)
        list.name,
    ];

    await tester.pumpWidget(const EchoApp(preview: true));
    await step();
    await tap(find.bySemanticsLabel('曲库'));
    await tap(find.text('歌单'));
    final create = find.bySemanticsLabel('新建歌单');
    expect(create, findsOneWidget);
    final before = names();

    // 留空不能保存；取消不建歌单。
    await tap(create);
    expect(find.text('歌单名称'), findsOneWidget);
    await tap(find.text('创建'));
    expect(find.byType(TextField), findsOneWidget);
    await tap(find.text('取消'));
    expect(find.byType(TextField), findsNothing);
    expect(names(), before);

    await tap(create);
    await tester.enterText(find.byType(TextField), '  通勤  ');
    await step();
    await tap(find.text('创建'));
    expect(find.byType(TextField), findsNothing);
    expect(names(), [before.first, '通勤', ...before.skip(1)]);
    expect(find.text('通勤'), findsOneWidget);

    // 电脑歌单经 Echo Link 只读。
    await tap(find.textContaining('MyGO'));
    expect(find.byType(PlaylistsGrid), findsOneWidget);
    expect(names(), isNot(contains('通勤')));
    expect(find.bySemanticsLabel('新建歌单'), findsNothing);
  });

  testWidgets('不能新建的曲库不显示新建格', (tester) async {
    final catalog = SampleLibrary();
    final lists = catalog.playlistsOf(SampleLibrary.pc);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              PlaylistsGrid(
                playlists: lists,
                entrance: const AlwaysStoppedAnimation(1),
                nowPlaying: (_) => false,
                onOpen: (_, _) {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    expect(find.text(lists.first.name), findsOneWidget);
    expect(catalog, isA<PlaylistAuthoring>());
  });
}
