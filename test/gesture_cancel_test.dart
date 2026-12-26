import 'package:echo_mobile/app/tablet_player_bar.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/sheet_pull.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/remote_mini_player.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/hold_scrub.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Track _track(String id, Duration duration) => Track(
  id: id,
  title: 'Song $id',
  artist: '',
  album: '',
  duration: duration,
  quality: const AudioQuality.lossless('FLAC'),
  cover: const CoverArt(0),
  indexKey: id,
);

final _settings = SettingsController();
final _a = _track('a', const Duration(minutes: 3));
final _b = _track('b', const Duration(minutes: 4));

/// 两首歌的队列，停在第一首、暂停，位置不随时间走。
PlayerController _pausedPlayer(WidgetTester tester) {
  final player = PlayerController();
  addTearDown(player.dispose);
  player.play(_a, queue: [_a, _b]);
  if (player.playing) player.toggle();
  player.seek(Duration.zero);
  return player;
}

Widget _app(PlayerController player, Widget home) => MaterialApp(
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  builder: (context, child) => SettingsScope(
    settings: _settings,
    child: PlayerScope(player: player, child: child!),
  ),
  home: home,
);

/// 播放页一直有动画，等不到完全静止；固定推进一秒，转场和回弹都已走完。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('长按快进', () {
    Future<TestGesture> press(
      WidgetTester tester,
      PlayerController player, {
      VoidCallback? onSeek,
    }) async {
      await tester.pumpWidget(
        _app(
          player,
          Center(
            child: HoldScrub(
              player: player,
              forward: true,
              onSeek: onSeek,
              child: const SizedBox.square(
                dimension: 80,
                child: ColoredBox(color: Colors.blue),
              ),
            ),
          ),
        ),
      );
      return tester.startGesture(tester.getCenter(find.byType(HoldScrub)));
    }

    for (final held in [false, true]) {
      testWidgets('切歌发生在长按${held ? "期间" : "识别前"}，新歌不被旧手势快进', (tester) async {
        final player = _pausedPlayer(tester);
        final finger = await press(tester, player);
        if (held) {
          await tester.pump(const Duration(milliseconds: 550));
          expect(player.position, const Duration(seconds: 3));
        }
        player.next();
        if (player.playing) player.toggle();
        player.seek(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 820));
        await finger.up();
        expect(player.track!.id, 'b');
        expect(player.position, const Duration(seconds: 1));
      });
    }

    testWidgets('第二指介入即停止步进，再次长按仍可用', (tester) async {
      final player = _pausedPlayer(tester);
      final first = await press(tester, player);
      await tester.pump(const Duration(milliseconds: 550));
      final center = tester.getCenter(find.byType(HoldScrub));
      final second = await tester.startGesture(center + const Offset(8, 0));
      await second.up();
      await tester.pump(const Duration(milliseconds: 430));
      await first.up();
      expect(player.position, const Duration(seconds: 3));
      final held = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 550));
      final outside = await tester.startGesture(const Offset(12, 12));
      await tester.pump(const Duration(milliseconds: 430));
      await outside.up();
      await held.up();
      expect(player.position, const Duration(seconds: 6));
      final fresh = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 550));
      await fresh.cancel();
      await tester.pump(const Duration(milliseconds: 430));
      expect(player.position, const Duration(seconds: 9));
    });

    testWidgets('第一步到达曲尾后不重复定位', (tester) async {
      final player = _pausedPlayer(tester);
      player.seek(player.duration - const Duration(seconds: 2));
      var seeks = 0;
      final finger = await press(tester, player, onSeek: () => seeks++);
      await tester.pump(const Duration(milliseconds: 1050));
      await finger.up();
      expect(player.position, player.duration - const Duration(seconds: 1));
      expect(seeks, 1);
    });

    for (final short in [false, true]) {
      testWidgets('快进不会倒退或重复定位${short ? "不足一秒的片段" : "已在最后一秒的歌曲"}', (
        tester,
      ) async {
        final player = _pausedPlayer(tester);
        if (short) {
          player.play(_track('clip', const Duration(milliseconds: 800)));
          if (player.playing) player.toggle();
        }
        final at = player.duration - const Duration(milliseconds: 200);
        player.seek(at);
        var seeks = 0;
        final finger = await press(tester, player, onSeek: () => seeks++);
        await tester.pump(const Duration(milliseconds: 900));
        await finger.up();
        expect(player.position, at);
        expect(seeks, 0);
      });
    }
  });

  group('进度条', () {
    Future<Rect> pumpSeekLine(
      WidgetTester tester,
      PlayerController player,
    ) async {
      await tester.pumpWidget(
        _app(
          player,
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 80,
                child: ListenableBuilder(
                  listenable: player,
                  builder: (context, _) =>
                      SeekLine(player: player, color: Colors.blue),
                ),
              ),
            ),
          ),
        ),
      );
      return tester.getRect(
        find
            .descendant(
              of: find.byType(SeekLine),
              matching: find.byType(GestureDetector),
            )
            .first,
      );
    }

    Future<TestGesture> dragTo(
      WidgetTester tester,
      Rect rail,
      double from,
      double to,
    ) async {
      final gesture = await tester.startGesture(
        Offset(rail.left + rail.width * from, rail.center.dy),
      );
      for (var i = 1; i <= 5; i++) {
        await gesture.moveTo(
          Offset(
            rail.left + rail.width * (from + (to - from) * i / 5),
            rail.center.dy,
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      return gesture;
    }

    testWidgets('横拖松手跳转一次', (tester) async {
      final player = _pausedPlayer(tester);
      final rail = await pumpSeekLine(tester, player);
      final gesture = await dragTo(tester, rail, .1, .5);
      expect(player.position, Duration.zero, reason: '拖动途中只预览');
      await gesture.up();
      await tester.pump();
      expect(player.position.inSeconds, closeTo(_a.duration.inSeconds * .5, 2));
    });

    testWidgets('拖动途中切歌：不把比例提交到新歌上', (tester) async {
      final player = _pausedPlayer(tester);
      final rail = await pumpSeekLine(tester, player);
      final gesture = await dragTo(tester, rail, .1, .5);
      player.next();
      await tester.pump();
      expect(player.track?.id, 'b');
      await gesture.moveTo(Offset(rail.left + rail.width * .8, rail.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(player.position.inSeconds, lessThan(2));
    });

    for (final interrupt in ['按下后切歌', '开始拖动前第二指按下', '点按预览后切歌']) {
      testWidgets('$interrupt，继续拖动或松手不跳转', (tester) async {
        final player = _pausedPlayer(tester);
        final rail = await pumpSeekLine(tester, player);
        final gesture = await tester.startGesture(rail.center);
        if (interrupt == '点按预览后切歌') {
          await tester.pump(const Duration(milliseconds: 150));
        }
        if (interrupt == '开始拖动前第二指按下') {
          final other = await tester.startGesture(const Offset(10, 10));
          await other.up();
        } else {
          player.next();
          if (player.playing) player.toggle();
        }
        await tester.pump();
        final at = player.position;
        await gesture.moveBy(const Offset(30, 0));
        await gesture.moveBy(const Offset(52, 0));
        await gesture.up();
        await tester.pump();
        expect(player.position, at);
        await tester.tapAt(rail.center);
        await tester.pump();
        expect(player.position, player.duration * .5);
      });
    }

    testWidgets('手势被打断：不跳转', (tester) async {
      final player = _pausedPlayer(tester);
      final rail = await pumpSeekLine(tester, player);
      final gesture = await dragTo(tester, rail, .1, .6);
      await gesture.cancel();
      await tester.pump();
      expect(player.position, Duration.zero);
    });
  });

  testWidgets('竖向列表到顶后下拉交给外层，拖动被打断时外层弹回', (tester) async {
    final target = _FakePullTarget();
    await tester.pumpWidget(
      MaterialApp(
        home: ScrollConfiguration(
          behavior: const ScrollBehavior().copyWith(
            physics: PullHandoffPhysics(
              target,
              parent: const ClampingScrollPhysics(),
            ),
          ),
          child: ListView(
            children: [
              for (var i = 0; i < 40; i++)
                SizedBox(height: 50, child: Text('item $i')),
            ],
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('item 2')),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(target.pulled, greaterThan(20));
    // 往回推：先还原外层，列表不动。
    await gesture.moveBy(const Offset(0, -10));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('item 0'), findsOneWidget);
    await gesture.cancel();
    await tester.pump();
    expect(target.released, [0]);
  });

  group('播放页下拉收起', () {
    Future<void> openPlayer(
      WidgetTester tester,
      PlayerController player,
    ) async {
      // 手机竖屏：横屏会换成左右分栏，标题不在下拉区里。
      tester.view
        ..physicalSize = const Size(1080, 2340)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final options = PlayerOptions(
        player: player,
        targets: const [CastTarget.local],
      );
      addTearDown(options.dispose);
      await tester.pumpWidget(
        _app(
          player,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openPlayerPage(
                  context,
                  PlayerPageConfig(
                    options: options,
                    lyrics: (_) async => const <LyricLine>[],
                    onOpenLink: () {},
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      expect(find.byType(PlayerPage), findsOneWidget);
    }

    Finder title() => find
        .descendant(of: find.byType(PlayerPage), matching: find.text('Song a'))
        .first;

    Future<TestGesture> pullDown(WidgetTester tester, double distance) async {
      final gesture = await tester.startGesture(tester.getCenter(title()));
      const steps = 10;
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, distance / steps));
        await tester.pump(const Duration(milliseconds: 30));
      }
      return gesture;
    }

    testWidgets('上滑打开队列，下拉队列返回播放页；取消上滑不打开', (tester) async {
      final player = _pausedPlayer(tester);
      await openPlayer(tester, player);
      final cancelled = await pullDown(tester, -160);
      await cancelled.cancel();
      await _settle(tester);
      expect(find.text('播放队列'), findsNothing);
      final open = await pullDown(tester, -160);
      await open.up();
      await _settle(tester);
      expect(find.text('播放队列'), findsOneWidget);
      final route = ModalRoute.of(tester.element(find.text('播放队列')))!;
      expect(route.barrierColor, const Color(0x00000000));
      expect(route.barrierDismissible, isTrue);
      await tester.drag(find.text('播放队列'), const Offset(0, 350));
      await _settle(tester);
      expect(find.text('播放队列'), findsNothing);
      expect(title(), findsOneWidget);
    });

    testWidgets('第二指介入后不收起播放页，也不拉出队列', (tester) async {
      final player = _pausedPlayer(tester);
      await openPlayer(tester, player);
      final top = tester.getTopLeft(title()).dy;
      for (final distance in [180.0, -160.0]) {
        final first = await pullDown(tester, distance);
        final second = await tester.startGesture(const Offset(120, 380));
        await second.up();
        await first.moveBy(Offset(0, distance * .65));
        await first.up();
        await _settle(tester);
        expect(find.byType(PlayerPage), findsOneWidget);
        expect(find.text('播放队列'), findsNothing);
        expect(tester.getTopLeft(title()).dy, moreOrLessEquals(top));
      }
    });

    testWidgets('拖动被打断：弹回原位，不收起', (tester) async {
      final player = _pausedPlayer(tester);
      await openPlayer(tester, player);
      final top = tester.getTopLeft(title()).dy;
      final gesture = await pullDown(tester, 200);
      expect(tester.getTopLeft(title()).dy, greaterThan(top + 100));
      await gesture.cancel();
      await _settle(tester);
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(tester.getTopLeft(title()).dy, moreOrLessEquals(top));
    });

    testWidgets('拉过阈值后往上甩：撤回；慢慢松手：收起', (tester) async {
      final player = _pausedPlayer(tester);
      await openPlayer(tester, player);
      final top = tester.getTopLeft(title()).dy;

      // 拉到 300 停一下，再快速往上甩 80：松手时仍在阈值以外，但方向是往上。
      // 速度按事件时间戳算，这里逐个给出。
      var at = Duration.zero;
      final fling = await tester.startGesture(tester.getCenter(title()));
      for (var i = 0; i < 10; i++) {
        at += const Duration(milliseconds: 30);
        await fling.moveBy(const Offset(0, 30), timeStamp: at);
        await tester.pump(const Duration(milliseconds: 30));
      }
      at += const Duration(milliseconds: 120);
      for (var i = 0; i < 4; i++) {
        at += const Duration(milliseconds: 8);
        await fling.moveBy(const Offset(0, -20), timeStamp: at);
        await tester.pump(const Duration(milliseconds: 8));
      }
      await fling.up(timeStamp: at);
      await _settle(tester);
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(tester.getTopLeft(title()).dy, moreOrLessEquals(top));

      final slow = await pullDown(tester, 240);
      await tester.pump(const Duration(milliseconds: 300));
      await slow.up();
      await _settle(tester);
      expect(find.byType(PlayerPage), findsNothing);
    });
  });

  group('迷你播放条', () {
    testWidgets('往上推打开播放页，往下拉交给外层', (tester) async {
      final player = _pausedPlayer(tester);
      var opened = 0, outer = 0;
      await tester.pumpWidget(
        _app(
          player,
          Scaffold(
            // 安卓真机的触摸阈值（8 dp）比 Flutter 默认的小；外层用它时，
            // 往上推仍要由迷你播放条接手。
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  gestureSettings: const DeviceGestureSettings(touchSlop: 8),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: GestureDetector(
                    onVerticalDragEnd: (_) => outer++,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: MiniPlayer(onOpen: () => opened++, onQueue: null),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(MiniPlayer));
      await tester.dragFrom(center, const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(outer, 1);
      expect(opened, 0);

      // 小步移动，像手指一样先后越过两个阈值。
      final up = await tester.startGesture(center);
      for (var i = 0; i < 20; i++) {
        await up.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await up.up();
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(outer, 1);

      // 推过阈值后被系统收走：不打开。
      final cut = await tester.startGesture(center);
      for (var i = 0; i < 20; i++) {
        await cut.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await cut.cancel();
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('滑动切歌默认无振动，主动开启后左右各一次，取消、短滑或关闭时不触发', (tester) async {
      final player = _pausedPlayer(tester);
      final calls = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        _settings.setAll({'haptics': true, 'swipeTrackHaptics': false});
      });
      await tester.pumpWidget(
        _app(player, Scaffold(body: MiniPlayer(onOpen: () {}, onQueue: null))),
      );
      Future<void> swipe(double dx, {bool cancel = false}) async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(MiniPlayer)),
        );
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(Offset(dx / 10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        if (cancel) {
          await gesture.cancel();
        } else {
          await gesture.up();
        }
        await _settle(tester);
      }

      expect(_settings.flag('swipeTrackHaptics'), isFalse);
      await swipe(-300);
      expect(player.track?.id, 'b');
      await swipe(300);
      expect(player.track?.id, 'a');
      expect(calls, isEmpty);

      _settings.set('swipeTrackHaptics', true);
      await swipe(-30);
      await swipe(-300, cancel: true);
      expect(calls, isEmpty);
      await swipe(-300);
      expect(player.track?.id, 'b');
      await swipe(300);
      expect(player.track?.id, 'a');
      expect(calls, List.filled(2, 'HapticFeedbackType.mediumImpact'));
      _settings.set('haptics', false);
      await swipe(-300);
      expect(player.track?.id, 'b');
      expect(calls, hasLength(2));
      _settings.setAll({'haptics': true, 'swipeTrackHaptics': false});
      await swipe(300);
      expect(player.track?.id, 'a');
      expect(calls, hasLength(2));
    });

    testWidgets('平板和电脑遥控播放条共用默认关闭的滑动切歌振动', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final player = _pausedPlayer(tester);
      final options = PlayerOptions(
        player: player,
        targets: const [CastTarget.local],
      );
      addTearDown(options.dispose);
      final remote = RemoteController();
      addTearDown(remote.dispose);
      final session = SampleRemote();
      await session.playQueue([
        for (final track in [_a, _b])
          PcQueueEntry(
            id: track.id,
            title: track.title,
            artist: track.artist,
            durationMs: track.duration.inMilliseconds,
          ),
      ], 0);
      remote.open(session, sample: true);
      final calls = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        _settings.set('swipeTrackHaptics', false);
      });
      await tester.pumpWidget(
        _app(
          player,
          Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: TabletPlayerBar.height,
                  child: TabletPlayerBar(
                    options: options,
                    onOpen: () {},
                    onQueue: null,
                  ),
                ),
                SizedBox(
                  width: 400,
                  child: RemoteMiniPlayer(remote: remote, onOpen: () {}),
                ),
              ],
            ),
          ),
        ),
      );
      await _settle(tester);
      Future<void> swipeBoth(double dx) async {
        for (final bar in [
          find.byType(TabletPlayerBar),
          find.byType(RemoteMiniPlayer),
        ]) {
          await tester.flingFrom(
            tester.getTopLeft(bar) + const Offset(148, 32),
            Offset(dx, 0),
            1100,
          );
          await _settle(tester);
        }
      }

      await swipeBoth(-100);
      expect(player.track?.id, 'b');
      expect(remote.connectedPlayback?.title, 'Song b');
      expect(calls, isEmpty);
      _settings.set('swipeTrackHaptics', true);
      await swipeBoth(100);
      expect(player.track?.id, 'a');
      expect(remote.connectedPlayback?.title, 'Song a');
      expect(calls, List.filled(2, 'HapticFeedbackType.mediumImpact'));

      // 电脑回报队列已到边界时，两边都不应振动或发出切歌指令。
      remote.playOnPc(const [
        PcQueueEntry(id: 'only', title: 'Only', artist: '', durationMs: 90000),
      ], 0);
      await _settle(tester);
      expect(remote.canSkip(1), isFalse);
      expect(remote.canSkip(-1), isFalse);
      expect(remote.skip(1), isFalse);
      for (final dx in [-100.0, 100.0]) {
        await tester.flingFrom(
          tester.getTopLeft(find.byType(RemoteMiniPlayer)) +
              const Offset(148, 32),
          Offset(dx, 0),
          1100,
        );
        await _settle(tester);
      }
      expect(remote.connectedPlayback?.trackId, 'only');
      expect(calls, hasLength(2));
    });

    testWidgets('左右滑被打断：标题回到原位，不切歌', (tester) async {
      final player = _pausedPlayer(tester);
      await tester.pumpWidget(
        _app(
          player,
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: MiniPlayer(onOpen: () {}, onQueue: null),
              ),
            ),
          ),
        ),
      );
      final title = find.text('Song a');
      final start = tester.getTopLeft(title).dx;
      final gesture = await tester.startGesture(tester.getCenter(title));
      // 拖过切歌阈值后才被打断：识别器已接手，取消时走的是「结束」回调。
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(-15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getTopLeft(title).dx, lessThan(start - 100));
      expect(find.text(player.previewTitle(forward: true)!), findsOneWidget);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title).dx, moreOrLessEquals(start));
      expect(player.track?.id, 'a');
    });
  });
}

class _FakePullTarget implements PullTarget {
  double pulled = 0;
  final released = <double>[];

  @override
  bool get mounted => true;

  @override
  bool get pulling => pulled > 0;

  @override
  double pullBy(double offset) {
    final next = pulled + offset;
    pulled = next < 0 ? 0 : next;
    return next < 0 ? next : 0;
  }

  @override
  void releasePull(double velocity) {
    released.add(velocity);
    pulled = 0;
  }
}
