import 'dart:async';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/library/playlist_track_picker.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('app.echo.platform/library');
  final songs = SampleLibrary().local
      .where((track) => track.id.startsWith('l'))
      .take(4)
      .toList();
  final field = find.byType(TextField);
  Finder row(int index) => find.widgetWithText(TrackTile, songs[index].title);

  Future<void> open(
    WidgetTester t,
    VoidCallback Function(BuildContext) action,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: action(context), child: const Text('开始')),
          ),
        ),
      ),
    );
    await t.tap(find.text('开始'));
    await t.pumpAndSettle();
  }

  Future<List<MethodCall>> destinations(
    WidgetTester t, {
    bool paged = false,
  }) async {
    final m = t.binding.defaultBinaryMessenger;
    final writes = <MethodCall>[];
    m.setMockMethodCallHandler(channel, (c) async {
      switch (c.method) {
        case 'playlistTargets':
          final query = (c.arguments['query'] as String? ?? '').trim();
          if (paged && query.isEmpty) {
            return [
              for (var i = 0; i < 51; i++)
                {'id': 'id-$i', 'title': '歌单 $i', 'count': 2, 'contains': 0},
            ];
          }
          if (query == '最旧歌单') {
            return [
              {'id': 'oldest', 'title': query, 'count': 2, 'contains': 0},
            ];
          }
          return [
            for (final title in [
              '晨间',
              '深夜慢跑',
              '慢跑热身',
              '轻音乐',
              '午后',
              '爵士',
              '放松',
              '雨天',
            ])
              if (title.contains(query))
                {'id': title, 'title': title, 'count': 2, 'contains': 0},
          ];
        case 'collection':
          return {'total': 0, 'entries': <Object>[]};
        case 'isFavorite':
          return false;
        case 'collectionChange':
          writes.add(c);
          return {'added': 1, 'present': 0, 'skipped': 0};
      }
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(channel, null));
    await open(
      t,
      (ctx) =>
          () => chooseDevicePlaylist(ctx, ['track']),
    );
    return writes;
  }

  testWidgets('加入歌单按名称请求首屏以外的目标', (t) async {
    final writes = await destinations(t, paged: true);
    expect(find.text('最旧歌单'), findsNothing);
    await t.enterText(field, '最旧歌单');
    await t.pumpAndSettle();
    final oldest = find.byWidgetPredicate((w) => w is Text && w.data == '最旧歌单');
    expect(oldest, findsOneWidget);
    await t.tap(oldest);
    await t.pumpAndSettle();
    expect(writes.single.arguments, {
      'action': 'addMany',
      'id': 'oldest',
      'trackIds': ['track'],
    });
  });

  testWidgets('键盘上方能直接选中匹配的歌单，横屏仍可点选', (t) async {
    final writes = await destinations(t);
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      final keyboard = size.height > 500 ? 330.0 : 215.0;
      t.view.viewInsets = const FakeViewPadding();
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      await t.showKeyboard(field);
      t.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await t.pumpAndSettle();
      expect(
        t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
        isTrue,
        reason: "IME focus at $size",
      );
      await t.enterText(field, '慢跑');
      await t.pumpAndSettle();
      final match = find.text('慢跑热身');
      expect(t.getBottomRight(match).dy, lessThan(size.height - keyboard));
      expect(match.hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    await t.tap(find.text('慢跑热身'));
    await t.pumpAndSettle();
    expect(writes.single.arguments, {
      'action': 'addMany',
      'id': '慢跑热身',
      'trackIds': ['track'],
    });
  });

  testWidgets('歌单无匹配时可用搜索词新建，必须明确点按才提交一次', (t) async {
    final writes = await destinations(t);
    await t.enterText(field, '  通勤  ');
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('没有匹配的歌单'), findsOneWidget);
    await t.tap(find.text('新建「通勤」并加入'));
    await t.pumpAndSettle();
    expect(writes.map((w) => w.arguments), [
      {
        'action': 'createWithTracks',
        'name': '通勤',
        'trackIds': ['track'],
      },
    ]);
  });

  testWidgets('未搜索时仍可直接新建，连按创建只写入一次', (t) async {
    final writes = await destinations(t);
    await t.tap(find.text('新建歌单'));
    await t.pumpAndSettle();
    await t.enterText(field.last, ' 后摇 ');
    await t.pumpAndSettle();
    final create = t.getCenter(find.text('创建'));
    await t.tapAt(create);
    await t.tapAt(create);
    await t.pumpAndSettle();
    expect(writes.map((call) => call.arguments), [
      {
        'action': 'createWithTracks',
        'name': '后摇',
        'trackIds': ['track'],
      },
    ]);
  });

  testWidgets('取消新建回到原歌单搜索，已有匹配时沿用词条作为草稿', (t) async {
    final writes = await destinations(t);
    await t.enterText(field, '慢跑');
    await t.pumpAndSettle();
    await t.tap(find.text('新建歌单'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field.last).controller!.text, '慢跑');
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(writes, isEmpty);
    expect(t.widget<TextField>(field).controller!.text, '慢跑');
    expect(find.text('慢跑热身'), findsOneWidget);
    await t.tap(find.text('深夜慢跑'));
    await t.pumpAndSettle();
    expect(writes.single.arguments['id'], '深夜慢跑');
  });

  testWidgets('切换搜索立即清除旧行，晚回包不覆盖失败和重试结果', (t) async {
    final latePage = Completer<TrackPickPage>();
    var fail = true;
    final offsets = <int>[];
    await open(
      t,
      (ctx) =>
          () => Navigator.push<List<String>>(
            ctx,
            MaterialPageRoute(
              builder: (_) => PlaylistTrackPicker.from(
                title: '通勤',
                load: (q, off, limit) async {
                  if (q == '慢') return latePage.future;
                  if (q == '新') {
                    offsets.add(off);
                    if (fail) throw const FormatException();
                    return (
                      tracks: [songs[2]],
                      present: <String>{},
                      nextOffset: null,
                    );
                  }
                  return (
                    tracks: [songs.first],
                    present: <String>{},
                    nextOffset: null,
                  );
                },
              ),
            ),
          ),
    );
    expect(row(0), findsOneWidget);
    await t.enterText(field, '慢');
    await t.pump();
    expect(find.byType(TrackTile), findsNothing);
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(field, '新');
    await t.pump(const Duration(milliseconds: 300));
    latePage.complete((
      tracks: [songs[1]],
      present: <String>{},
      nextOffset: null,
    ));
    await t.pumpAndSettle();
    expect(find.byType(TrackTile), findsNothing);
    expect(find.text('没能加载歌曲'), findsOneWidget);
    fail = false;
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(row(2), findsOneWidget);
    expect(row(1), findsNothing);
    expect(offsets, [0, 0]);
  });

  testWidgets('续页失败保留已选和首屏，重试只取失败的下一页', (t) async {
    final offsets = <int>[];
    await open(
      t,
      (ctx) =>
          () => Navigator.push<List<String>>(
            ctx,
            MaterialPageRoute(
              builder: (_) => PlaylistTrackPicker.from(
                title: '通勤',
                load: (q, off, limit) async {
                  offsets.add(off);
                  if (offsets.length == 2) throw Exception('offline');
                  return (
                    tracks: [songs[off]],
                    present: <String>{},
                    nextOffset: off == 0 ? 1 : null,
                  );
                },
              ),
            ),
          ),
    );
    expect(offsets, [0, 1]);
    await t.tap(row(0));
    await t.pumpAndSettle();
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(offsets, [0, 1, 1]);
    expect(find.text('加入 1 首'), findsOneWidget);
    expect(row(0), findsOneWidget);
    expect(row(1), findsOneWidget);
  });

  testWidgets('部分加入时核对歌单，只留下未加入的歌供重试', (t) async {
    final m = t.binding.defaultBinaryMessenger;
    final writes = <List<String>>[];
    final checks = <List<String>>[];
    m.setMockMethodCallHandler(channel, (call) async {
      final ids = List<String>.from(call.arguments['trackIds']);
      if (call.method == 'collectionChange') {
        writes.add(ids);
        return writes.length == 1
            ? {'added': 1, 'present': 1, 'skipped': 1}
            : {'added': 1, 'present': 0, 'skipped': 0};
      }
      if (call.method == 'playlistContains') {
        checks.add(ids);
        return [songs[0].id, songs[2].id];
      }
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(channel, null));
    await open(
      t,
      (ctx) =>
          () => Navigator.push<List<String>>(
            ctx,
            MaterialPageRoute(
              builder: (_) => PlaylistTrackPicker.from(
                title: '通勤',
                load: (q, off, limit) async =>
                    (tracks: songs, present: <String>{}, nextOffset: null),
                onAdd: (tracks) => addPickedTracksToDevicePlaylist(ctx, 'p1', [
                  for (final track in tracks) track.id,
                ]),
              ),
            ),
          ),
    );
    for (var i = 0; i < 3; i++) {
      await t.tap(row(i));
      await t.pumpAndSettle();
    }
    await t.tap(find.text('加入 3 首'));
    await t.pumpAndSettle();
    expect(find.text('还有 1 首没加入'), findsOneWidget);
    expect(find.byType(TrackTile), findsOneWidget);
    expect(row(1), findsOneWidget);
    await t.tap(find.text('继续选歌'));
    await t.pumpAndSettle();
    expect(find.text('已加入'), findsNWidgets(2));
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    final original = [songs[0].id, songs[1].id, songs[2].id];
    expect(checks, [original]);
    expect(writes, [
      original,
      [songs[1].id],
    ]);
    expect(find.byType(PlaylistTrackPicker), findsNothing);
  });

  testWidgets('跨搜索核对和取消单项，误返回保留草稿，慢写入与重试不会重复提交', (t) async {
    final writes = <List<String>>[];
    final pending = Completer<bool>();
    final retry = Completer<bool>();
    await open(
      t,
      (ctx) =>
          () => Navigator.push<List<String>>(
            ctx,
            MaterialPageRoute(
              builder: (_) => PlaylistTrackPicker.from(
                title: '通勤',
                load: (q, off, limit) async => (
                  tracks: q.isEmpty ? songs : [songs[2]],
                  present: {songs.first.id},
                  nextOffset: null,
                ),
                onAdd: (tracks) async {
                  writes.add([for (final track in tracks) track.id]);
                  final ok = await (writes.length == 1
                      ? pending.future
                      : retry.future);
                  return {
                    if (ok)
                      for (final song in tracks) song.id,
                  };
                },
              ),
            ),
          ),
    );
    expect(find.text('已加入'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^播放 ')), findsNothing);
    await t.tap(row(1));
    await t.pumpAndSettle();
    await t.enterText(field, '成都');
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    await t.tap(row(2));
    await t.pumpAndSettle();
    await t.tap(find.text('查看已选'));
    await t.pumpAndSettle();
    expect(find.byType(TrackTile), findsNWidgets(2));
    expect(t.getTopLeft(row(1)).dy, lessThan(t.getTopLeft(row(2)).dy));
    await t.tap(row(1));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '成都');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.text('继续选歌'));
    await t.pumpAndSettle();
    expect(writes, isEmpty);
    final add = find.text('加入 1 首');
    await t.tap(add);
    await t.tap(add);
    await t.pump();
    expect(writes, [
      [songs[2].id],
    ]);
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byType(PlaylistTrackPicker), findsOneWidget);
    pending.complete(false);
    await t.pumpAndSettle();
    expect(find.text('加入失败，已保留选择'), findsOneWidget);
    await t.tap(find.text('重试'));
    await t.pump();
    // A route opened during the write should stay on screen after success.
    final nav = Navigator.of(t.element(find.byType(PlaylistTrackPicker)));
    unawaited(
      nav.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('播放页'))),
      ),
    );
    await t.pumpAndSettle();
    retry.complete(true);
    await t.pumpAndSettle();
    expect(find.text('播放页'), findsOneWidget);
    nav.pop();
    await t.pumpAndSettle();
    expect(writes, [
      [songs[2].id],
      [songs[2].id],
    ]);
    expect(find.byType(PlaylistTrackPicker), findsNothing);
  });
}
