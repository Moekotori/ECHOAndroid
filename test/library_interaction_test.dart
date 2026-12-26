import 'dart:async';

import 'package:echo_mobile/app/app_shell.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/device_track_selection.dart';
import 'package:echo_mobile/features/library/library_tag_batch.dart';
import 'package:echo_mobile/features/library/smart_playlist_page.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/tag_editor/tag_change_review.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const lib = MethodChannel('app.echo.platform/library');

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 800));
  await t.pump();
}

Future<void> start(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  addTearDown(t.view.reset);
}

Future<void> tap(WidgetTester t, Finder target) async {
  await t.tap(target.hitTestable().first);
  await step(t);
}

Future<void> tab(WidgetTester t, String name) =>
    tap(t, find.bySemanticsLabel(name));
Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await step(t);
}

Future<({List<String> writes, Completer<void> pause})> library(
  WidgetTester t, {
  List<MethodCall>? rules,
}) async {
  await start(t);
  final m = t.binding.defaultBinaryMessenger;
  final writes = <String>[], pause = Completer<void>();
  const progress = EventChannel('app.echo.platform/library/progress');
  m.setMockStreamHandler(
    progress,
    MockStreamHandler.inline(onListen: (_, s) {}),
  );
  m.setMockMethodCallHandler(lib, (c) async {
    if (c.method == 'saveSmartPlaylist') {
      rules?.add(c);
      return 'local:rule:1';
    }
    if (c.method == 'tracks') {
      return {
        'totalCount': 8,
        'nextOffset': null,
        'tracks': [
          for (var i = 0; i < 8; i++)
            {
              'id': 's$i',
              'title': 'Song $i',
              'artist': 'Artist',
              'durationMs': 60000,
              'clipStartMs': 0,
              'clipEndMs': 0,
            },
        ],
      };
    }
    if (c.method == 'collection') return {'entries': [], 'total': 0};
    if (c.method == 'readTrackTags') {
      return {
        'title': 'old song',
        'artist': 'old',
        'album': 'old album',
        'canEdit': true,
      };
    }
    if (c.method == 'saveTrackTags') {
      writes.add(c.arguments['trackId']);
      if (writes.length == 1) await pause.future;
    }
    return null;
  });
  final player = PlayerController();
  final settings = SettingsController();
  final remote = RemoteController();
  final memory = PageMemory(values: {'local/main/kind': 'songs'});
  final catalog = SampleLibrary();
  addTearDown(() {
    m.setMockStreamHandler(progress, null);
    m.setMockMethodCallHandler(lib, null);
    remote.dispose();
    player.dispose();
    settings.dispose();
  });
  await t.pumpWidget(
    MaterialApp(
      theme: echoTheme(Brightness.light),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      builder: (_, child) => SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: ConnectedDevice(
            name: null,
            sample: false,
            controller: remote,
            child: PageMemoryScope(memory: memory, child: child!),
          ),
        ),
      ),
      home: AppShell(
        remote: remote,
        feed: catalog.homeFeed,
        catalog: null,
        deviceLibrary: LocalMusicLibrary.device!,
        initialTab: 1,
        linkPage: (_) => const SizedBox(),
      ),
    ),
  );
  await step(t);
  await step(t);
  expect(find.text('Song 0'), findsOneWidget);
  return (writes: writes, pause: pause);
}

Future<void> selectThree(WidgetTester t) async {
  await t.longPress(find.text('Song 0'));
  await step(t);
  await tap(t, find.text('Song 1'));
  await tap(t, find.text('Song 2'));
  expect(
    t
        .widget<DeviceTrackSelectionBar>(find.byType(DeviceTrackSelectionBar))
        .count,
    3,
  );
}

Future<void> changeTags(WidgetTester t) async {
  await selectThree(t);
  await tab(t, '编辑标签');
  await t.enterText(find.byType(TextField).first, 'Edited artist');
  await step(t);
  FocusManager.instance.primaryFocus?.unfocus();
  await step(t);
}

Future<void> openRules(WidgetTester t) async {
  await tap(t, find.text('歌单'));
  if (find.text('新建智能歌单').hitTestable().evaluate().isEmpty) {
    await tab(t, '更多操作');
  }
  await tap(t, find.text('新建智能歌单'));
  await step(t);
}

void main() {
  testWidgets('手机列表可独立切换时长、大小和文件夹', (tester) async {
    await start(tester);
    final prefs = SettingsController();
    addTearDown(prefs.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: SettingsScope(
            settings: prefs,
            child: TrackTile(
              track: const Track(
                id: 'id',
                title: 'Song',
                artist: 'Singer',
                album: 'Album',
                duration: Duration(seconds: 181),
                quality: AudioQuality.lossless('FLAC'),
                cover: CoverArt(1),
                indexKey: 'S',
                folder: 'Music/Test',
                sizeBytes: 12500000,
              ),
              isCurrent: false,
              playing: false,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('3:01'), findsOneWidget);
    expect(find.textContaining('Music/Test'), findsNothing);
    prefs.setAll({
      'showTrackDuration': false,
      'showTrackSize': true,
      'showTrackFolder': true,
    });
    await tester.pump();
    expect(find.text('3:01'), findsNothing);
    expect(find.textContaining('12.5 MB · Music/Test'), findsOneWidget);
  });

  testWidgets('智能歌单固定保存入口避让底栏、横屏和软键盘，提交一次', (t) async {
    final calls = <MethodCall>[];
    await library(t, rules: calls);
    await openRules(t);
    final save = find.widgetWithText(FilledButton, '保存');
    await t.enterText(find.byType(TextFormField).first, '夜晚');
    await step(t);
    for (final (size, ime) in [
      (const Size(390, 844), 0.0),
      (const Size(320, 660), 0.0),
      (const Size(430, 932), 0.0),
      (const Size(780, 360), 0.0),
      (const Size(780, 360), 182.0),
      (const Size(390, 844), 320.0),
      (const Size(390, 844), 0.0),
    ]) {
      t.view.physicalSize = size;
      t.view.viewInsets = FakeViewPadding(bottom: ime);
      await step(t);
      await step(t);
      expect(save.hitTestable(), findsOneWidget, reason: '$size / $ime');
      final limit = ime > 0
          ? size.height - ime
          : t.getRect(find.byType(MiniPlayer)).top;
      expect(t.getRect(save).bottom, lessThanOrEqualTo(limit));
      if (ime > 0) {
        expect(t.getRect(save).bottom, closeTo(limit - 12, 1));
      }
    }
    await tab(t, '收起导航栏');
    await step(t);
    await t.ensureVisible(find.byType(DropdownButton<String>));
    await step(t);
    expect(find.byType(DropdownButton<String>).hitTestable(), findsOneWidget);
    await tap(t, save);
    await step(t);
    expect(calls.single.arguments['name'], '夜晚');
    expect(find.byType(SmartPlaylistPage), findsNothing);
  });
  testWidgets('智能歌单校验失败标记范围并定位首个错误，返回可继续或放弃', (t) async {
    final calls = <MethodCall>[];
    await library(t, rules: calls);
    await openRules(t);
    final fields = find.byType(TextFormField);
    for (final (index, text) in [
      (9, '2025'),
      (10, '2020'),
      (11, '300'),
      (12, '120'),
    ]) {
      await t.enterText(fields.at(index), text);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await step(t);
    await t.ensureVisible(fields.last);
    await step(t);
    final save = find.widgetWithText(FilledButton, '保存');
    await tap(t, save);
    await step(t);
    expect(calls, isEmpty);
    expect(find.text('请填写此项').hitTestable(), findsOneWidget);
    expect(find.text('最晚年份不能早于最早年份'), findsOneWidget);
    expect(find.text('最长时长不能短于最短时长'), findsOneWidget);
    await t.enterText(fields.first, '傍晚');
    await step(t);
    FocusManager.instance.primaryFocus?.unfocus();
    await step(t);
    await back(t);
    await tap(t, find.text('继续编辑'));
    expect(find.text('傍晚'), findsOneWidget);
    await tab(t, '曲库');
    await tap(t, find.text('放弃'));
    await step(t);
    expect(find.byType(SmartPlaylistPage), findsNothing);
    expect(calls, isEmpty);
  });
  testWidgets('系统返回只操作前台标签，后台批量草稿与选择保持不变', (t) async {
    await library(t);
    await changeTags(t);
    await tab(t, '设置');
    await tap(t, find.text('音频处理'));
    await back(t);
    await tab(t, '曲库');
    await step(t);
    expect(find.text('Edited artist'), findsOneWidget);
    await back(t);
    await tap(t, find.text('放弃'));
    await step(t);
    expect(find.byType(LibraryTagBatch), findsNothing);
    expect(
      t
          .widget<DeviceTrackSelectionBar>(find.byType(DeviceTrackSelectionBar))
          .count,
      3,
    );
  });
  testWidgets('批量写入中重按曲库不会打断，全部成功点击完成返回曲库', (t) async {
    final f = await library(t);
    await changeTags(t);
    await tap(t, find.widgetWithText(FilledButton, '核对改动'));
    await tap(t, find.widgetWithText(FilledButton, '保存'));
    expect(f.writes, ['s0']);
    expect(find.widgetWithText(FilledButton, '正在保存…'), findsOneWidget);
    await back(t);
    await tab(t, '曲库');
    await step(t);
    expect(find.byType(TagChangeReview), findsOneWidget);
    f.pause.complete();
    await step(t);
    await step(t);
    expect(f.writes, ['s0', 's1', 's2']);
    expect(find.text('已保存 3 首，失败 0 首'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tap(t, find.widgetWithText(FilledButton, '完成'));
    await step(t);
    expect(find.byType(TagChangeReview), findsNothing);
    expect(find.byType(LibraryTagBatch), findsNothing);
    expect(find.byType(DeviceTrackSelectionBar), findsNothing);
    expect(find.text('Song 0'), findsOneWidget);
  });
}
