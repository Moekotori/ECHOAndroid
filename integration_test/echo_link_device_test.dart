import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/nav_bar.dart';
import 'package:echo_mobile/design/morph_tabs.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/hub/link_hub_page.dart';
import 'package:echo_mobile/features/onboarding/onboarding_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/main.dart' as mobile;
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const address = String.fromEnvironment('ECHO_TEST_PC');
  const query = String.fromEnvironment('ECHO_TEST_QUERY');
  testWidgets('Flutter Android plays a real PC catalog on the phone', (
    tester,
  ) async {
    Future<void> until(
      bool Function() ready,
      String step, {
      Duration timeout = const Duration(seconds: 20),
    }) async {
      final elapsed = Stopwatch()..start();
      while (!ready() && elapsed.elapsed < timeout) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready(), isTrue, reason: step);
    }

    await mobile.main();
    final nav = find.byType(EchoNavBar);
    await until(() => nav.evaluate().isNotEmpty, 'normal application started');
    expect(tester.widget<EchoApp>(find.byType(EchoApp)).preview, isFalse);
    final onboarding = find.byType(OnboardingPage);
    if (onboarding.evaluate().isNotEmpty) {
      final skip = find.text(tester.element(onboarding).l10n.onboardingSkip);
      await tester.tap(skip.hitTestable());
      await until(() => onboarding.evaluate().isEmpty, 'onboarding dismissed');
    }
    tester.widget<EchoNavBar>(nav).onSelect(2);
    await until(
      () => find.byType(LinkHubPage).evaluate().isNotEmpty,
      'Link page',
    );
    final page = tester.widget<LinkHubPage>(find.byType(LinkHubPage));
    final remote = page.remote;
    final target = LinkTarget.parse(address);
    unawaited(page.directory.add(address));
    await until(() => remote.connectedDevice != null, 'PC connection');
    final pc = remote.companion!;
    final name = remote.connectedDevice!.name;
    if (target.pairingId != null) {
      expect(remote.connectedDevice!.authorization, LinkAuthorization.paired);
    }
    final first = await pc.catalog.browse();
    final hits = await pc.catalog.browse(query: query);
    expect(
      hits.entries.where((e) => e.kind == 'track' && e.canPlay),
      isNotEmpty,
    );
    final selected = hits.entries.firstWhere(
      (e) => e.kind == 'track' && e.canPlay,
    );
    if (const bool.fromEnvironment('ECHO_TEST_PC_TRANSPORT')) {
      try {
        if (const bool.fromEnvironment('ECHO_TEST_PC_ORIGINATED_PLAY')) {
          await pc.stop();
          await until(
            () => remote.connectedPlayback?.playing == false,
            'PC waiting for a desktop command',
          );
          debugPrint('ECHO_FLUTTER_PC_READY ${selected.id}');
          await until(
            () =>
                remote.connectedPlayback?.trackId == selected.id &&
                remote.connectedPlayback?.playing == true &&
                find.text(selected.title).evaluate().isNotEmpty,
            'PC console play reached Flutter without a phone-side command',
          );
          debugPrint('ECHO_FLUTTER_VERIFIED pc-originated-playback');
        } else {
          await pc.playTrack(selected.id);
        }
        await until(() => remote.connectedPlayback?.playing == true, 'PC play');
        remote.toggle();
        await until(
          () => !remote.busy && remote.connectedPlayback?.state == 'paused',
          'PC paused from Flutter',
        );
        expect((await pc.read()).state, 'paused');
        remote.toggle();
        await until(
          () => !remote.busy && remote.connectedPlayback?.playing == true,
          'PC resumed from Flutter',
        );
        expect((await pc.read()).playing, isTrue);
        debugPrint('ECHO_FLUTTER_VERIFIED pc-play-pause-resume');
      } finally {
        await pc.stop();
      }
    }
    final initial = await pc.read();
    final queue = await pc.queue();
    tester.widget<EchoNavBar>(nav).onSelect(1);
    final sources = find.byWidgetPredicate(
      (w) => w is MorphTabs && w.labels.contains(name),
    );
    final label = find
        .descendant(of: sources, matching: find.text(name))
        .hitTestable();
    await until(() => label.evaluate().isNotEmpty, 'PC library source ready');
    await tester.tap(label.first);
    final catalog = find.byType(PcCatalogPage);
    await until(() => catalog.evaluate().isNotEmpty, 'PC library tab');
    final field = find.descendant(
      of: catalog,
      matching: find.byType(EditableText),
    );
    await tester.enterText(field.first, query);
    final row = find
        .descendant(of: catalog, matching: find.text(selected.title))
        .hitTestable();
    await until(() => row.evaluate().isNotEmpty, 'search result');
    await tester.tap(row.first);
    final phone = tester.widget<PcCatalogPage>(catalog).phone!;
    try {
      await until(
        () => phone.nativeState.linkTrackId == selected.id && phone.playing,
        'phone began streaming',
      );
      final length = phone.duration.inMilliseconds;
      expect(length, greaterThan(2000));
      final seek = Duration(milliseconds: length ~/ 2);
      phone.seek(seek);
      await until(
        () => (phone.nativeState.position - seek).inMilliseconds.abs() < 2500,
        'native seek',
        timeout: const Duration(seconds: 5),
      );
      final seekMs = phone.nativeState.position.inMilliseconds;
      debugPrint(
        'ECHO_FLUTTER_VERIFIED ${jsonEncode({'songs': first.total, 'matches': hits.total, 'queue': queue.total, 'nativeSeekMs': seekMs})}',
      );
      if (const bool.fromEnvironment('ECHO_TEST_REMOTE_VOLUME')) {
        final original = (await pc.read()).volume;
        expect(original, isNotNull);
        final old = (original! * 100).round();
        final changed = old == 100 ? 99 : old + 1;
        try {
          await pc.setVolume(changed / 100);
          expect(((await pc.read()).volume! * 100).round(), changed);
        } finally {
          await pc.setVolume(old / 100);
        }
        expect(((await pc.read()).volume! * 100).round(), old);
        debugPrint('ECHO_FLUTTER_VERIFIED pc-volume $old->$changed->$old');
      }
      if (const bool.fromEnvironment('ECHO_TEST_SCAN_PHONE')) {
        final library = page.services.library!;
        final permissionWait = Stopwatch()..start();
        while (!await library.hasAudioAccess()) {
          expect(permissionWait.elapsed, lessThan(const Duration(seconds: 8)));
          await tester.pump(const Duration(milliseconds: 200));
        }
        await library.startScan();
        final elapsed = Stopwatch()..start();
        while (!(await library.latestScan()).isFinished) {
          expect(elapsed.elapsed, lessThan(const Duration(seconds: 15)));
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
      if (const bool.fromEnvironment(
        'ECHO_TEST_PHONE_SHARE',
        defaultValue: true,
      )) {
        final share = pc.phoneLibrary!;
        await share.start(name: 'ECHO Flutter LAN test');
        try {
          expect(share.state, PhoneLibraryState.sharing);
          const inspectionSeconds = int.fromEnvironment(
            'ECHO_TEST_SHARE_SECONDS',
          );
          if (inspectionSeconds > 0) {
            debugPrint('ECHO_FLUTTER_VERIFIED share-ready-for-desktop');
            await tester.pump(
              Duration(seconds: inspectionSeconds.clamp(0, 120)),
            );
          }
        } finally {
          await share.stop();
        }
        debugPrint('ECHO_FLUTTER_VERIFIED share-registered-and-cleared');
      }
      if (hits.entries.where((e) => e.canPlay && e.kind == 'track').length >
          1) {
        final nativeQueue = await const LocalPlaybackQueue().snapshot();
        expect(
          nativeQueue.tracks.length,
          greaterThan(1),
          reason: 'PC search selection loaded the next result on the phone',
        );
        phone.next();
        await until(
          () =>
              phone.nativeState.linkTrackId != null &&
              phone.nativeState.linkTrackId != selected.id &&
              phone.playing,
          'next PC track on phone',
          timeout: const Duration(seconds: 5),
        );
        debugPrint('ECHO_FLUTTER_VERIFIED next-pc-track-on-phone');
      }
      phone.toggle();
      await until(() => !phone.playing, 'phone paused');
      final desktop = await pc.read();
      expect(desktop.queueRevision, initial.queueRevision);
      expect(desktop.trackId, initial.trackId);
      debugPrint('ECHO_FLUTTER_VERIFIED phone-paused-pc-unchanged');
      remote.disconnect();
      expect(remote.connectedDevice, isNull);
      // A plain address reuses the credential saved by the first connection.
      unawaited(page.directory.add(target.origin.toString()));
      await until(() => remote.connectedDevice?.name == name, 'reconnect');
      if (target.pairingId != null) {
        expect(remote.connectedDevice!.authorization, LinkAuthorization.paired);
      }
      debugPrint('ECHO_FLUTTER_VERIFIED reconnected');
    } finally {
      if (phone.playing) phone.toggle();
      remote.disconnect();
    }
  }, skip: address.isEmpty || query.isEmpty);
}
