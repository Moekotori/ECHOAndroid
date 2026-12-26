import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/track_clips_sheet.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _track = Track(
  id: 's',
  title: '安和桥',
  artist: '宋冬野',
  album: '安和桥北',
  duration: Duration(minutes: 3),
  quality: AudioQuality.lossless('FLAC'),
  cover: CoverArt(0),
  indexKey: 'A',
);

class _Player extends PlayerController {
  String id = _track.id;
  int milliseconds = 42100;
  Duration? sought;
  ({int startMs, int endMs})? loop;
  @override
  Duration get duration => _track.duration;
  @override
  Duration get position => Duration(milliseconds: milliseconds);
  @override
  LocalPlaybackSnapshot get nativeState => LocalPlaybackSnapshot(
    trackId: id,
    duration: duration,
    position: position,
    abLoop: loop,
  );
  @override
  void seek(Duration position) => sought = position;
  void changeSong() {
    id = 'next';
    notifyListeners();
  }
}

void main() {
  const library = MethodChannel('app.echo.platform/library');
  const playback = MethodChannel('app.echo.platform/playback');
  final range = find.byType(RangeSlider);
  final name = find.byType(TextFormField);
  late _Player player;
  late List<MethodCall> actions;
  late List<Map<Object?, Object?>> clips;
  var readFails = false, writeFails = false, withChapters = false;

  setUp(() {
    player = _Player();
    addTearDown(player.dispose);
    actions = [];
    clips = [];
    readFails = writeFails = withChapters = false;
  });
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(library, (c) async {
      switch (c.method) {
        case 'trackClips':
          if (readFails) throw PlatformException(code: 'unavailable');
          return clips;
        case 'cueChapters':
          return [
            if (withChapters) {'index': 2, 'positionMs': 60000},
          ];
        case 'trackBookmarks':
          return [];
        case 'saveTrackClip':
          if (writeFails) throw PlatformException(code: 'unavailable');
          actions.add(c);
          clips.add({...c.arguments as Map, 'id': 'clip1'});
          return null;
        case 'deleteTrackClip':
          actions.add(c);
          clips.removeWhere((clip) => clip['id'] == c.arguments['id']);
          return null;
        case 'editTrackBookmark':
          actions.add(c);
          return null;
        default:
          fail(c.method);
      }
    });
    bus.setMockMethodCallHandler(playback, (c) async {
      actions.add(c);
      return null;
    });
    addTearDown(() {
      bus.setMockMethodCallHandler(library, null);
      bus.setMockMethodCallHandler(playback, null);
    });
    await t.pumpWidget(
      PlayerScope(
        player: player,
        child: MaterialApp(
          locale: const Locale('zh'),
          theme: echoTheme(Brightness.light),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ToastHost(
              bottom: 0,
              child: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showTrackClips(context, player, _track),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tap(t, find.text('打开'));
  }

  testWidgets(
    'drag both paused clip boundaries, preview without writing and save once',
    (t) async {
      await mount(t);
      final bounds = t.getRect(range);
      await t.dragFrom(
        bounds.centerLeft + const Offset(24, 0),
        const Offset(70, 0),
      );
      await t.pumpAndSettle();
      await t.dragFrom(
        t.getRect(range).centerRight - const Offset(24, 0),
        const Offset(-84, 0),
      );
      await t.pumpAndSettle();
      final values = t.widget<RangeSlider>(range).values;
      expect(values.start, greaterThan(0));
      expect(values.end, lessThan(player.duration.inMilliseconds));
      expect(actions, isEmpty);
      await tap(t, find.text('开始循环'));
      expect(actions.single.method, 'setAbLoop');
      expect(actions.single.arguments['startMs'], values.start.round());
      expect(actions.single.arguments['endMs'], values.end.round());
      await tap(t, find.text('收藏片段'));
      final text = t.widget<TextFormField>(name).controller!;
      expect(text.text, contains(' – '));
      expect(text.selection.textInside(text.text), text.text);
      final proposed = text.text;
      await tap(t, find.text('保存'));
      expect(actions.last.method, 'saveTrackClip');
      expect(clips.single['label'], proposed);
      expect(clips.single['startMs'], values.start.round());
      expect(clips.single['endMs'], values.end.round());
      expect(find.text('已收藏片段'), findsOneWidget);
    },
  );

  testWidgets(
    'retry loading and saving, keep the label, cancel and confirm deletion',
    (t) async {
      readFails = true;
      await mount(t);
      readFails = false;
      await tap(t, find.text('重试'));
      expect(find.text('重试'), findsNothing);
      await tap(t, find.text('将当前位置设为 B'));
      await tap(t, find.text('收藏片段'));
      await t.enterText(name, '   ');
      await tap(t, find.text('保存'));
      expect(find.text('请输入名称'), findsOneWidget);
      writeFails = true;
      await t.enterText(name, '副歌');
      await tap(t, find.text('保存'));
      expect(find.text('操作失败，请重试'), findsOneWidget);
      expect(t.widget<TextFormField>(name).controller!.text, '副歌');
      expect(actions, isEmpty);
      writeFails = false;
      await tap(t, find.text('保存'));
      expect(find.text('副歌'), findsOneWidget);
      await tap(t, find.byTooltip('删除片段'));
      await tap(t, find.text('取消'));
      expect(actions.length, 1);
      expect(clips.single['label'], '副歌');
      await tap(t, find.byTooltip('删除片段'));
      await tap(t, find.widgetWithText(TextButton, '删除片段'));
      expect(actions.last.arguments, {'id': 'clip1'});
      expect(find.text('副歌'), findsNothing);
    },
  );

  testWidgets(
    'validate A and B, bookmark the original position, and guard chapter seeks after a song change',
    (t) async {
      player.milliseconds = 12000;
      withChapters = true;
      await mount(t);
      await tap(t, find.text('将当前位置设为 A'));
      player.milliseconds = 12499;
      await tap(t, find.text('将当前位置设为 B'));
      expect(find.text('B 至少要比 A 晚 0.5 秒'), findsOneWidget);
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, '收藏片段')).enabled,
        isFalse,
      );
      player.milliseconds = 12500;
      await tap(t, find.text('将当前位置设为 B'));
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, '收藏片段')).enabled,
        isTrue,
      );
      await tap(t, find.text('保存播放书签'));
      player.milliseconds = 16000;
      await t.enterText(name, '');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('请输入名称'), findsOneWidget);
      await t.enterText(name, '开场');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(actions.single.arguments, {
        'id': 's',
        'positionMs': 12500,
        'label': '开场',
      });
      await tap(t, find.text('INDEX 02'));
      expect(player.sought, const Duration(minutes: 1));
      player.changeSong();
      await t.pumpAndSettle();
      expect(range, findsNothing);
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, 'INDEX 02')).enabled,
        isFalse,
      );
    },
  );

  testWidgets(
    'changing an existing loop needs an explicit update, and stop stays available',
    (t) async {
      player.loop = (startMs: 10000, endMs: 30000);
      await mount(t);
      expect(find.text('停止循环'), findsOneWidget);
      await tap(t, find.text('将当前位置设为 B'));
      expect(actions, isEmpty);
      await tap(t, find.text('更新循环范围'));
      expect(actions.single.arguments['endMs'], 42100);
      expect(actions.single.arguments['clear'], isFalse);
      await tap(t, find.text('停止循环'));
      expect(actions.last.arguments['clear'], isTrue);
    },
  );
}
