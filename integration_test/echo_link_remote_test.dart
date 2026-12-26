import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/hub/link_established.dart';
import 'package:echo_mobile/features/connect/hub/link_hub_page.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/pc_queue_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/remote_mini_player.dart';
import 'package:echo_mobile/features/onboarding/onboarding_page.dart';
import 'package:echo_mobile/features/player/play_pause_ring.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/main.dart' as mobile;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// 由 Windows 验证工具启动。配对链接只通过调试包的私有目录传递。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const run = bool.fromEnvironment('ECHO_REMOTE_CHECK');
  testWidgets('Android 遥控播放条与 Windows ECHO 双向切歌和振动', (tester) async {
    Future<void> until(bool Function() done, String step) async {
      final elapsed = Stopwatch()..start();
      while (!done() && elapsed.elapsed < const Duration(seconds: 15)) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(done(), isTrue, reason: step);
    }

    // 等待 PC 在指定的播放状态取样后再执行下一个触摸操作。
    Future<String> checkpoint(String step) async {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/echo-check-$step');
      debugPrint('ECHO_REMOTE_CHECK $step');
      await until(file.existsSync, 'PC acknowledgement for $step');
      final value = (await file.readAsString()).trim();
      await file.delete();
      return value;
    }

    await mobile.main();
    final nav = find.byType(EchoNavBar);
    await until(() => nav.evaluate().isNotEmpty, 'Android app shell');
    expect(tester.widget<EchoApp>(find.byType(EchoApp)).preview, isFalse);
    final onboarding = find.byType(OnboardingPage);
    if (onboarding.evaluate().isNotEmpty) {
      final skip = find.text(tester.element(onboarding).l10n.onboardingSkip);
      await tester.tap(skip.hitTestable());
      await until(() => onboarding.evaluate().isEmpty, 'onboarding dismissed');
    }
    final settings = SettingsScope.read(tester.element(nav));
    expect(settings.flag('swipeTrackHaptics'), isFalse);
    final haptics = settings.flag('haptics');
    final language = settings.text('language');
    tester.widget<EchoNavBar>(nav).onSelect(2);
    final hub = find.byType(LinkHubPage);
    await until(() => hub.evaluate().isNotEmpty, 'Link page');
    final page = tester.widget<LinkHubPage>(hub);
    final remote = page.remote;
    final pairing = await checkpoint('pair');
    await page.directory.add(pairing);
    await until(() => remote.connectedDevice != null, 'v2 connection');
    expect(remote.connectedDevice!.authorization, LinkAuthorization.paired);
    // 配对成功动画有独立的按键振动，等它结束再开始切歌计数。
    await tester.pump();
    await until(
      () => find.byType(LinkEstablished).evaluate().isEmpty,
      'pairing animation complete',
    );
    final pc = remote.companion!;
    final hits = await pc.catalog.browse(query: 'EchoQA1226');
    final tracks =
        hits.entries.where((e) => e.kind == 'track' && e.canPlay).toList()
          ..sort((a, b) => a.title.compareTo(b.title));
    expect(tracks.map((e) => e.title), [
      'EchoQA1226A',
      'EchoQA1226B',
      'EchoQA1226C',
    ]);
    final bar = find.byType(RemoteMiniPlayer);
    final ring = find.descendant(of: bar, matching: find.byType(PlayPauseRing));
    Future<void> visible(int index, bool playing) async {
      final track = tracks[index];
      final title = find.descendant(of: bar, matching: find.text(track.title));
      await until(
        () =>
            !remote.busy &&
            remote.connectedPlayback?.trackId == track.id &&
            remote.connectedPlayback?.playing == playing &&
            title.evaluate().isNotEmpty &&
            ring.evaluate().isNotEmpty &&
            tester.widget<PlayPauseRing>(ring).playing == playing,
        'Android playback bar ${track.title}, playing = $playing',
      );
      final actual = await pc.read();
      expect(actual.trackId, track.id);
      expect(actual.playing, playing);
      // 等待播放图标切换和系统触感结束后，再由主机采集截图和振动记录。
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.descendant(of: bar, matching: find.text('未知艺人')),
        findsOneWidget,
      );
      expect(find.text('Unknown Artist'), findsNothing);
    }

    Future<void> swipe(double dx) async {
      expect(remote.canSkip(dx < 0 ? 1 : -1), isTrue);
      await tester.flingFrom(
        tester.getTopLeft(bar) + const Offset(133, 32),
        Offset(dx, 0),
        1100,
      );
    }

    Future<void> checkArtists(Widget screen, String step) async {
      final navigator = Navigator.of(tester.element(hub));
      final route = CupertinoPageRoute<void>(builder: (_) => screen);
      final opened = navigator.push(route);
      Finder rows(String text) =>
          find.descendant(of: find.byWidget(screen), matching: find.text(text));
      await until(() => rows(tracks.first.title).evaluate().isNotEmpty, step);
      await tester.pump(const Duration(milliseconds: 600));
      expect(rows('未知艺人'), findsNWidgets(3));
      expect(rows('Unknown Artist'), findsNothing);
      await checkpoint(step);
      navigator.pop();
      await tester.pump(const Duration(milliseconds: 500));
      await opened;
      await until(
        () => find.byWidget(screen).evaluate().isEmpty,
        'close $step',
      );
    }

    try {
      settings.set('language', 'zh');
      settings.set('haptics', true);
      final queue = [
        for (final track in tracks)
          PcQueueEntry(
            id: track.id,
            title: track.title,
            artist: track.subtitle,
            durationMs: (track.metadata['durationMs'] as num?)?.toInt() ?? 0,
          ),
      ];
      remote.playOnPc(queue, 0);
      await visible(0, true);
      await checkpoint('playing');
      // Windows 控制台主动暂停。先核对手机界面，再读 PC 独立快照。
      await visible(0, false);
      await checkpoint('paused');
      await tester.tap(ring);
      await visible(0, true);
      await checkpoint('resumed');
      await swipe(-106);
      await visible(1, true);
      await checkpoint('default');
      settings.set('swipeTrackHaptics', true);
      await tester.pump();
      await swipe(-106);
      await visible(2, true);
      await checkpoint('enabled');
      final gesture = await tester.startGesture(
        tester.getTopLeft(bar) + const Offset(112, 32),
      );
      await gesture.moveBy(const Offset(95, 0));
      await gesture.cancel();
      await tester.pump(const Duration(milliseconds: 350));
      await visible(2, true);
      await checkpoint('cancelled');
      settings.set('haptics', false);
      await tester.pump();
      await swipe(105);
      await visible(1, true);
      await checkpoint('disabled');
      // Windows 主动换曲，手机没有调用刷新接口。
      await visible(2, true);
      await checkpoint('reflected');
      await checkArtists(PcQueuePage(remote: remote, session: pc), 'queue');
      await checkArtists(PcCatalogPage(remote: remote, session: pc), 'catalog');

      // 重复排入同一首。拖到 75% 时 PC 主动切到下一项，旧手势不能定位新项。
      remote.playOnPc([queue.first, queue.first, queue.last], 0);
      await visible(0, true);
      final firstId = remote.connectedPlayback!.currentQueueId;
      expect(firstId, isNotNull);
      openLinkDevice(
        tester.element(hub),
        peer: page.directory.connected!,
        directory: page.directory,
        remote: remote,
        services: page.services,
      );
      final seek = find.byWidgetPredicate(
        (w) => w is LinkPlaybackProgress && !w.compact,
      );
      await until(() => seek.evaluate().isNotEmpty, 'full PC progress');
      await tester.pump(const Duration(milliseconds: 650));
      final area = tester.getRect(seek);
      final start = Offset(area.left + area.width * .25, area.top + 10);
      Future<TestGesture> drag() async {
        final finger = await tester.startGesture(start);
        await finger.moveBy(Offset(area.width * .25, 0));
        await tester.pump();
        await finger.moveBy(Offset(area.width * .25, 0));
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          find.descendant(of: seek, matching: find.text('0:33')),
          findsOneWidget,
        );
        return finger;
      }

      final stale = await drag();
      await checkpoint('dragging');
      await until(
        () =>
            remote.connectedPlayback?.currentQueueId != null &&
            remote.connectedPlayback?.currentQueueId != firstId,
        'second queue item',
      );
      await stale.moveBy(const Offset(20, 0));
      await stale.up();
      await tester.pump(const Duration(milliseconds: 450));
      final second = await pc.read();
      expect(second.trackId, tracks.first.id);
      expect(second.currentQueueId, isNot(firstId));
      expect(second.positionMs, lessThan(10000));
      await checkpoint('sameSong');
      remote.toggle();
      await until(
        () => !remote.busy && remote.connectedPlayback?.playing == false,
        'paused before seek',
      );
      await tester.pump(const Duration(milliseconds: 400));
      final paused = await pc.read();
      expect(paused.playing, isFalse);
      await checkpoint('seekBase');
      for (final step in ['seekCancel', 'seekSecond']) {
        final finger = await drag();
        if (step == 'seekCancel') {
          await finger.cancel();
        } else {
          final extra = await tester.startGesture(start);
          await extra.up();
          await finger.moveBy(const Offset(20, 0));
          await finger.up();
        }
        await tester.pump(const Duration(milliseconds: 380));
        final after = await pc.read();
        expect(after.currentQueueId, paused.currentQueueId);
        expect(after.positionMs, closeTo(paused.positionMs, 100));
        await checkpoint(step);
      }
      await tester.tapAt(Offset(area.center.dx, area.top + 10));
      await until(
        () =>
            !remote.busy &&
            ((remote.connectedPlayback?.positionMs ?? 0) -
                        paused.durationMs / 2)
                    .abs() <
                250,
        'tap to half',
      );
      await tester.pump(const Duration(milliseconds: 350));
      final half = await pc.read();
      expect(half.currentQueueId, paused.currentQueueId);
      expect(half.positionMs, closeTo(paused.durationMs / 2, 250));
      expect(half.playing, isFalse);
      await checkpoint('seekHalf');
    } finally {
      settings.set('swipeTrackHaptics', false);
      settings.set('haptics', haptics);
      settings.set('language', language);
      await pc.stop();
      remote.disconnect();
    }
  }, skip: !run);
}
