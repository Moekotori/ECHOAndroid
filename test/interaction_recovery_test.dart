import 'dart:convert';
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/app_shell.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/features/connect/remote_mini_player.dart';
import 'package:echo_mobile/features/lyrics/lyrics_edit.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_gestures.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/app/player_dock.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/library/device_track_selection.dart';
import 'package:echo_mobile/features/library/library_tag_batch.dart';
import 'package:echo_mobile/features/lyrics/lyrics_management.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/tag_editor/tag_lyrics_editor.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const lib = MethodChannel('app.echo.platform/library');
  Widget app(Widget page) => MaterialApp(
    localizationsDelegates: appLocalizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: Scaffold(body: page),
  );
  Future<void> size(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
  }

  Future<void> step(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
  }

  Future<void> library(
    WidgetTester t, {
    required int count,
    List<String>? calls,
    bool? Function()? needsSettings,
    bool Function()? hasAccess,
    bool chooseFolder = false,
  }) async {
    await size(t);
    final m = t.binding.defaultBinaryMessenger;
    const p = MethodChannel('app.echo.platform/playback');
    for (final ch in const [
      EventChannel('app.echo.platform/playback/state'),
      EventChannel('app.echo.platform/library/progress'),
    ]) {
      m.setMockStreamHandler(
        ch,
        MockStreamHandler.inline(onListen: (_, sink) {}),
      );
      addTearDown(() => m.setMockStreamHandler(ch, null));
    }
    m.setMockMethodCallHandler(p, (c) async => null);
    m.setMockMethodCallHandler(lib, (c) async {
      calls?.add(c.method);
      if (c.method == 'tracks') {
        return {
          'totalCount': count,
          'nextOffset': null,
          'tracks': [
            for (var i = 0; i < count; i++)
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
      if (c.method == 'selectFolder' && chooseFolder) {
        return {
          'token': 'fixture',
          'id': 'selected',
          'rules': {'watch': true},
        };
      }
      if (c.method == 'confirmFolder') {
        expect(c.arguments['token'], 'fixture');
        return {};
      }
      if (c.method == 'startScan' ||
          c.method == 'scanLibrary' && hasAccess?.call() == true) {
        if (c.method == 'startScan') {
          expect(c.arguments['folderId'], 'selected');
        }
        return {
          'id': 'scan',
          'phase': 'preparing',
          'scannedCount': 0,
          'insertedCount': 0,
          'updatedCount': 0,
          'deletedCount': 0,
          'skippedCount': 0,
          'unmatchedCueCount': 0,
        };
      }
      if (c.method == 'scanLibrary') {
        throw PlatformException(code: 'audioPermission');
      }
      if (c.method == 'requestAudioAccess') return false;
      if (c.method == 'audioNeedsSettingsAfterDenial') {
        return needsSettings?.call();
      }
      if (c.method == 'readTrackTags') {
        return {
          'title': 'Song',
          'artist': 'Artist',
          'album': 'Album',
          'canEdit': true,
        };
      }
      if (c.method == 'saveTrackTags' && c.arguments['trackId'] == 's1') {
        throw PlatformException(code: 'permissionDenied');
      }
      if (c.method == 'hasAudioAccess') return hasAccess?.call() ?? true;
      if (c.method == 'searchTrackWindow') {
        return {'tracks': [], 'totalCount': 0};
      }
      if (c.method == 'searchAlbumWindow') {
        return {'albums': [], 'totalCount': 0};
      }
      if (c.method == 'collection') return {'entries': [], 'total': 0};
      if (c.method == 'searchMoments' || c.method == 'searchHistory') return [];
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final settings = SettingsController();
    addTearDown(() {
      player.dispose();
      settings.dispose();
      m.setMockMethodCallHandler(lib, null);
      m.setMockMethodCallHandler(p, null);
    });
    final memory = PageMemory(
      values: {
        'library-search/query': 'old',
        'library-search/category': 'artists',
      },
    );
    await t.pumpWidget(
      PageMemoryScope(
        memory: memory,
        child: SettingsScope(
          settings: settings,
          child: ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(
              player: player,
              child: app(
                DeviceLibraryPage(
                  library: LocalMusicLibrary.device!,
                  startTab: LocalCollectionKind.songs,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('拒绝后重新申请音乐权限，系统设置返回后重启扫描', (t) async {
    final calls = <String>[];
    var settings = false;
    var allowed = false;
    await library(
      t,
      count: 0,
      calls: calls,
      needsSettings: () => settings,
      hasAccess: () => allowed,
    );
    await t.tap(find.text('扫描本机音乐'));
    await t.pumpAndSettle();
    expect(find.text('只选一个文件夹'), findsOneWidget);
    expect(find.text('去设置授权'), findsNothing);
    expect(find.text('打开设置'), findsNothing);
    calls.clear();
    settings = true;
    await t.tap(find.text('允许访问手机音乐'));
    await t.pumpAndSettle();
    expect(calls, [
      'scanLibrary',
      'requestAudioAccess',
      'audioNeedsSettingsAfterDenial',
    ]);
    expect(find.text('允许访问手机音乐'), findsNothing);
    expect(find.text('只选一个文件夹'), findsOneWidget);
    for (final grant in [false, true]) {
      allowed = grant;
      calls.clear();
      await t.tap(find.text('去设置授权'));
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(calls, [
        'openAppPermissions',
        'hasAudioAccess',
        if (grant) 'scanLibrary',
      ]);
    }
  });

  testWidgets('仅扫描所选文件夹，不会再次请求系统音乐权限', (t) async {
    final calls = <String>[];
    await library(
      t,
      count: 0,
      calls: calls,
      needsSettings: () => true,
      chooseFolder: true,
    );
    await t.tap(find.text('扫描本机音乐'));
    await t.pumpAndSettle();
    calls.clear();
    await t.tap(find.text('只选一个文件夹'));
    await t.pumpAndSettle();
    expect(calls, ['selectFolder', 'confirmFolder', 'startScan']);
  });

  testWidgets('旧版宿主保留设置入口，选文件夹取消后不申请全库权限', (t) async {
    final calls = <String>[];
    await library(t, count: 0, calls: calls);
    await t.tap(find.text('扫描本机音乐'));
    await t.pumpAndSettle();
    expect(find.text('打开设置'), findsOneWidget);
    calls.clear();
    await t.tap(find.text('只选一个文件夹'));
    await t.pumpAndSettle();
    expect(calls, ['selectFolder']);
    expect(find.text('允许访问手机音乐'), findsOneWidget);
  });

  testWidgets('跨曲库搜索带入关键词并清除旧类别，返回保留原搜索', (t) async {
    final calls = <String>[];
    await library(t, count: 3, calls: calls);
    await t.tap(find.byIcon(Icons.search_rounded));
    await t.pumpAndSettle();
    expect(find.text('搜索曲目'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'Song');
    await step(t);
    await t.tap(find.text('搜全部曲库'));
    await step(t);
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      'Song',
    );
    expect(calls, containsAll(['searchTrackWindow', 'searchAlbumWindow']));
    await t.binding.handlePopRoute();
    await step(t);
    expect(find.text('搜全部曲库'), findsOneWidget);
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      'Song',
    );
  });

  testWidgets('取消批量标签编辑保留多选，部分写入后只去掉成功曲目', (t) async {
    final calls = <String>[];
    await library(t, count: 5, calls: calls);
    await t.longPress(find.text('Song 0'));
    await t.pumpAndSettle();
    await t.tap(find.text('Song 1'));
    await t.pumpAndSettle();
    int selected() => t
        .widget<DeviceTrackSelectionBar>(find.byType(DeviceTrackSelectionBar))
        .count;
    expect(selected(), 2);
    await t.tap(find.bySemanticsLabel('编辑标签').first);
    await t.pumpAndSettle();
    expect(find.byType(LibraryTagBatch), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(selected(), 2);
    await t.tap(find.bySemanticsLabel('编辑标签').first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'New artist');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, '核对改动'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect(calls.where((m) => m == 'saveTrackTags'), hasLength(2));
    expect(find.widgetWithText(FilledButton, '重试'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(selected(), 1);
    await t.tap(find.bySemanticsLabel('编辑标签').first);
    await t.pumpAndSettle();
    expect(
      t.widget<LibraryTagBatch>(find.byType(LibraryTagBatch)).tracks.single.id,
      's1',
    );
  });
  testWidgets('编辑歌词保留翻译、逐字时间和背景人声，保存失败留在编辑器', (t) async {
    await size(t);
    final m = t.binding.defaultBinaryMessenger;
    Map? sent;
    var failRead = true;
    var fail = true;
    var restored = 0;
    addTearDown(() => m.setMockMethodCallHandler(lib, null));
    final preview = {
      'format': 'ttml',
      'synced': true,
      'offsetMs': 0,
      'metadata': <String, String>{},
      'lines': [
        {
          'startMs': 1000,
          'text': '蓝天',
          'translation': 'Blue sky',
          'romanization': 'lan tian',
          'background': false,
          'words': [
            {'startMs': 1000, 'text': '蓝'},
            {'startMs': 1500, 'text': '天'},
          ],
          'alternateTexts': [],
        },
        {
          'startMs': 2000,
          'text': '和声',
          'background': true,
          'words': [],
          'alternateTexts': [],
        },
      ],
    };
    m.setMockMethodCallHandler(lib, (c) async {
      if (c.method == 'lyricsSelection') {
        if (failRead) throw PlatformException(code: 'readFailed');
        return {
          'name': 'Lyrics.json',
          'text': 'sample',
          'lossy': false,
          'preview': preview,
        };
      }
      if (c.method == 'echoLinkLocalSync') return '{"offsetMs":0}';
      if (c.method == 'previewLyrics') return preview;
      if (c.method == 'hasPreviousLyrics') return sent != null;
      if (c.method == 'restorePreviousLyrics') {
        expect(c.arguments['trackId'], 's');
        restored++;
      }
      if (c.method == 'saveLyricsSelection') {
        if (fail) throw PlatformException(code: 'writeFailed');
        sent = c.arguments as Map;
      }
      return null;
    });
    await t.pumpWidget(
      app(
        Builder(
          builder: (ctx) => TextButton(
            onPressed: () => manageTrackLyrics(
              ctx,
              trackId: 's',
              title: 'T',
              artist: 'A',
              current: [],
              position: () => Duration.zero,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('编辑歌词与打轴'), findsNothing);
    expect(find.textContaining('原歌词读取失败'), findsOneWidget);
    failRead = false;
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    await t.tap(find.text('编辑歌词与打轴'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    final before = t
        .widget<EditableText>(find.byType(EditableText))
        .controller
        .text;
    expect(before, '[00:01.000]蓝天');
    await t.enterText(find.byType(EditableText), before.replaceFirst('蓝', '晴'));
    await t.pump();
    await t.tap(find.text('保存'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      contains('晴天'),
    );
    fail = false;
    await t.tap(find.text('保存'));
    await step(t);
    await step(t);
    expect(sent!['edited'], true);
    expect(sent!['fileName'], 'Lyrics.json');
    final lines = jsonDecode(sent!['text'] as String)['lines'] as List;
    expect(lines.first['text'], '晴天');
    expect(lines.first['translation'], 'Blue sky');
    expect(lines.first['romanization'], 'lan tian');
    expect(lines.first['words'].first['text'], '晴');
    expect(lines.first['words'].last['start'], 1500);
    expect(lines.last['background'], true);
    expect(find.byType(EditableText), findsNothing);
    await t.tap(find.text('open'));
    await step(t);
    await t.tap(find.text('恢复上版歌词'));
    await step(t);
    expect(restored, 0);
    await t.tap(find.widgetWithText(FilledButton, '恢复上版歌词'));
    await step(t);
    expect(restored, 1);
  });
  testWidgets('内嵌歌词返回可继续编辑、保留到标签草稿', (t) async {
    await size(t);
    String? result = 'pending';
    await t.pumpWidget(
      app(
        Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              result = await openLyricsEditor(
                ctx,
                initial: 'before',
                accent: Colors.black,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), 'changed');
    await t.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(result, 'pending');
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      'changed',
    );
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    await t.tap(find.text('保留到标签草稿'));
    await t.pumpAndSettle();
    expect(result, 'changed');
  });
  testWidgets('取消拖动不切换底栏、不弹出播放器', (t) async {
    await size(t);
    final collapsed = ValueNotifier(false);
    var index = 0, opened = 0;
    await t.pumpWidget(
      app(
        Align(
          alignment: Alignment.bottomCenter,
          child: PlayerDock(
            collapsed: collapsed,
            player: (tail) => const SizedBox(width: 390, height: 64),
            nav: (tail) => EchoNavBar(
              index: 0,
              onSelect: (i) => index = i,
              trailing: tail,
            ),
            onOpenPlayer: () => opened++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    var g = await t.startGesture(const Offset(48, 811));
    await g.moveBy(const Offset(35, 0));
    await t.pump();
    await g.moveBy(const Offset(208, 0));
    await t.pump();
    await g.cancel();
    await t.pumpAndSettle();
    expect(index, 0);
    g = await t.startGesture(const Offset(48, 812));
    await g.moveBy(const Offset(0, -36));
    await t.pump();
    await g.moveBy(const Offset(0, -73));
    await t.pump();
    await g.cancel();
    await t.pumpAndSettle();
    expect(opened, 0);
  });

  test('打轴移动本行词时间，新增行不挪用译文，无法对齐会提示', () {
    final draft = LyricsEdit(
      selected: null,
      current: const [
        LyricLine(
          Duration(seconds: 1),
          '蓝天',
          translation: 'Sky',
          words: [
            LyricWord(
              Duration(seconds: 1),
              '蓝',
              end: Duration(milliseconds: 1500),
            ),
            LyricWord(Duration(milliseconds: 1500), '天'),
          ],
        ),
        LyricLine(Duration(seconds: 2), '第二句', translation: 'Second'),
      ],
      originalTime: (ms) => ms,
    );
    final changed = draft.apply('[00:00.500]新行\n[00:01.200]蓝天\n[00:02.000]第二句');
    final rows = jsonDecode(changed.text)['lines'] as List;
    expect(changed.warn, false);
    expect(rows[0]['translation'], isNull);
    expect(rows[1]['words'][0]['end'], 1700);
    expect(rows[1]['words'][1]['start'], 1700);
    expect(rows.last['translation'], 'Second');
    expect(draft.apply('[00:01.000]蓝天').warn, true);
    expect(draft.apply('[00:01.000]彩云飞\n[00:02.000]第二句').warn, true);
    expect(() => draft.apply('无时间\n[00:01.000]蓝天'), throwsFormatException);
  });

  Future<void> preview(WidgetTester t) async {
    await size(t);
    t.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(t.platformDispatcher.clearLocalesTestValue);
    await t.pumpWidget(const EchoApp(preview: true));
    await step(t);
  }

  testWidgets('本机没有歌曲时也能切回电脑，点空播放条仍可挑歌', (t) async {
    await size(t);
    final player = PlayerController();
    addTearDown(player.dispose);
    var choices = 0, browses = 0;
    await t.pumpWidget(
      PlayerScope(
        player: player,
        child: app(
          MiniPlayer(
            onOpen: () => fail('没有歌曲时不打开播放器'),
            onQueue: null,
            onChooseControls: () => choices++,
            onBrowse: () => browses++,
          ),
        ),
      ),
    );
    await step(t);
    await t.tap(find.bySemanticsLabel('控制哪台设备').first);
    await step(t);
    expect(choices, 1);
    expect(browses, 0);
    await t.tap(find.text('选一首歌开始播放'));
    await step(t);
    expect(browses, 1);
  });

  testWidgets('遥控条定位设备，本机点歌切回本机控制且不断开，能切回电脑', (t) async {
    await preview(t);
    final shell = t.widget<AppShell>(find.byType(AppShell));
    await t.tap(find.bySemanticsLabel('互联'));
    await step(t);
    await step(t);
    final remote = shell.remote;
    expect(remote.connectedPlayback, isNotNull);
    remote.setRemoteMode(true);
    await step(t);
    await t.tap(find.text('电台').first);
    await step(t);
    expect(find.text('Echo Link'), findsNothing);
    await t.tap(find.byType(RemoteMiniPlayer));
    await step(t);
    expect(find.text('Echo Link'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('曲库'));
    await step(t);
    final first = SampleLibrary().tracksOf(SampleLibrary.device).first.title;
    await t.tap(find.text(first));
    await step(t);
    expect(remote.remoteMode, false);
    expect(remote.connectedPlayback, isNotNull);
    expect(find.byType(RemoteMiniPlayer), findsNothing);
    expect(
      find.descendant(of: find.byType(MiniPlayer), matching: find.text(first)),
      findsOneWidget,
    );
    final previous = remote.connectedPlayback!.playing;
    final local = PlayerScope.read(t.element(find.byType(AppShell)));
    await t.tap(
      find
          .descendant(
            of: find.byType(MiniPlayer),
            matching: find.bySemanticsLabel('暂停'),
          )
          .first,
    );
    await step(t);
    expect(local.playing, false);
    expect(remote.connectedPlayback!.playing, previous);
    await t.tap(find.bySemanticsLabel('控制哪台设备').first);
    await step(t);
    expect(find.textContaining('已暂停 · $first'), findsOneWidget);
    await t.tap(find.widgetWithText(ListTile, 'MyGO'));
    await step(t);
    expect(remote.remoteMode, true);
    expect(find.byType(RemoteMiniPlayer), findsOneWidget);
    await t.binding.setSurfaceSize(const Size(1280, 800));
    await step(t);
    await t.tap(find.bySemanticsLabel('控制哪台设备').first);
    await step(t);
    await t.tap(find.widgetWithText(ListTile, '这台手机'));
    await step(t);
    expect(remote.remoteMode, false);
    await t.tap(find.bySemanticsLabel('控制哪台设备').first);
    await step(t);
    await t.tap(find.widgetWithText(ListTile, 'MyGO'));
    await step(t);
    expect(remote.remoteMode, true);
  });

  testWidgets('首次切换提示长按，播放设置也能直接切到单曲循环', (t) async {
    await preview(t);
    await t.tap(find.byType(MiniPlayer));
    await step(t);
    await step(t);
    await t.tap(find.bySemanticsLabel('播放方式：列表循环'));
    await step(t);
    expect(find.text('长按可直接选择'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await step(t);
    await t.tap(find.bySemanticsLabel('播放方式：本地智能电台'));
    await step(t);
    expect(find.text('长按可直接选择'), findsNothing);
    await t.tap(find.bySemanticsLabel('播放设置'));
    await step(t);
    expect(find.text('随机播放规则'), findsOneWidget);
    final mode = find.text('播放方式');
    await t.ensureVisible(mode);
    await t.tap(mode);
    await step(t);
    await t.tap(find.text('单曲循环').last);
    await step(t);
    expect(PlayerScope.read(t.element(mode)).playMode, PlayMode.loopOne);
    expect(find.text('单曲循环'), findsOneWidget);
    await t.binding.handlePopRoute();
    await step(t);
    await t.longPress(find.bySemanticsLabel('播放方式：单曲循环'));
    await step(t);
    await t.tap(find.text('列表循环').last);
    await step(t);
    expect(find.bySemanticsLabel('播放方式：列表循环'), findsOneWidget);
  });

  testWidgets('首次播放手势说明可打开，之后可从播放设置查看', (t) async {
    await preview(t);
    await t.tap(find.byType(MiniPlayer));
    await step(t);
    await step(t);
    expect(find.byType(PlayerGestureTip), findsOneWidget);
    await t.tap(find.text('双击封面收藏歌曲'));
    await step(t);
    expect(find.text('上滑封面打开队列'), findsOneWidget);
    await t.binding.handlePopRoute();
    await step(t);
    await t.tap(find.bySemanticsLabel('播放设置'));
    await step(t);
    expect(find.text('播放手势'), findsOneWidget);
    await t.binding.handlePopRoute();
    await step(t);
    await t.binding.handlePopRoute();
    await step(t);
    await t.tap(find.byType(MiniPlayer));
    await step(t);
    await step(t);
    expect(find.text('双击封面收藏歌曲'), findsNothing);
  });

  testWidgets('向下浏览长曲库自动收起，反向滚动展开底栏', (t) async {
    await preview(t);
    await t.tap(find.bySemanticsLabel('曲库'));
    await step(t);
    final dock = t.widget<PlayerDock>(find.byType(PlayerDock));
    expect(dock.collapsed.value, false);
    await t.dragFrom(const Offset(164, 510), const Offset(0, -234));
    await step(t);
    expect(dock.collapsed.value, true);
    await t.tap(find.byType(MiniPlayer));
    await step(t);
    expect(find.bySemanticsLabel('播放设置'), findsWidgets);
    await t.binding.handlePopRoute();
    await step(t);
    await t.dragFrom(const Offset(164, 370), const Offset(0, 130));
    await step(t);
    expect(dock.collapsed.value, false);
  });
}
