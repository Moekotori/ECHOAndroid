import 'dart:async';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/broadcast/episode_detail_page.dart';
import 'package:echo_mobile/features/broadcast/play_station.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/unified_search_page.dart';
import 'package:echo_mobile/features/navidrome/navidrome_account.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'unified_search_test.dart' show tracks, empty;

void main() {
  const playback = MethodChannel('app.echo.platform/playback');
  const catalog = MethodChannel('app.echo.platform/library');
  const cloud = MethodChannel('app.echo.platform/cloud');
  late List<String> writes;
  late PlayerController player;
  late RemoteController remote;
  late TestDefaultBinaryMessenger bus;
  Future<void> setup(WidgetTester t) async {
    bus = t.binding.defaultBinaryMessenger;
    writes = [];
    bus.setMockMethodCallHandler(playback, (m) async {
      writes.add(m.method);
      if (m.method == 'saveNavidromeQueue') {
        expect(m.arguments, containsPair('revision', 'r1'));
      }
      return null;
    });
    remote = RemoteController()
      ..setForeground(false)
      ..open(SampleRemote(), sample: true);
    await t.pump();
    remote.setRemoteMode(true);
    expect(remote.remoteMode, true);
    player = PlayerController(onLocalPlay: () => remote.setRemoteMode(false));
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() async {
      for (final c in [playback, catalog, cloud]) {
        bus.setMockMethodCallHandler(c, null);
      }
      player.dispose();
      remote.dispose();
      await t.binding.setSurfaceSize(null);
    });
  }

  Widget app(Widget child) => PlayerScope(
    player: player,
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: echoTheme(Brightness.light),
      home: ConnectedDevice(
        name: 'PC',
        sample: false,
        controller: remote,
        remoteMode: remote.remoteMode,
        child: child,
      ),
    ),
  );
  for (final mode in ['slow', 'error', 'ready']) {
    testWidgets('queue upload when read is $mode', (t) async {
      await setup(t);
      final delayed = Completer<Object?>();
      final data = {
        'entries': [
          for (var i = 0; i < 1100; i++)
            {
              'key': '$i',
              'id': 'cloud:navidrome-test:$i',
              'name': 'Row $i',
              'title': 'Row $i',
              'durationMs': 180000,
            },
        ],
        'revision': 'r1',
        'index': 1001,
        'position': 10000,
      };
      var reads = 0;
      bus.setMockMethodCallHandler(cloud, (call) async {
        reads++;
        if (mode == 'slow') return delayed.future;
        if (mode == 'error') throw PlatformException(code: 'network');
        return data;
      });
      await t.pumpWidget(
        app(
          const NavidromeAccountPage(
            library: NavidromeLibrary(),
            source: 'navidrome-test',
            view: NavidromeAccountView.queue,
          ),
        ),
      );
      if (mode != 'slow') await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.cloud_upload_outlined));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      final dialog = find
          .text(
            'Saving replaces the server queue with the current phone queue.',
          )
          .evaluate()
          .isNotEmpty;

      expect(dialog, mode == 'ready');
      expect(writes, isEmpty);
      expect(reads, 1);
      if (mode == 'ready') {
        await t.tap(find.text('Save').last);
        await t.pumpAndSettle();
        expect(writes, ['saveNavidromeQueue']);
      }
      if (mode == 'slow') delayed.complete(data);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
  testWidgets('search local moments when remote active', (t) async {
    await setup(t);
    bus.setMockMethodCallHandler(catalog, (call) async {
      if (call.method == 'searchTrackWindow') return tracks('Empty', 0, 0);
      if (call.method == 'searchMoments') {
        return [
          {
            'id': 'ab:clip',
            'title': 'Q7 clip',
            'track': 'One',
            'artist': 'Band',
            'position': 12000,
            'endMs': 28000,
          },
          {
            'id': 'song:4000',
            'title': 'Q7 point',
            'track': 'One',
            'artist': 'Band',
            'position': 4000,
          },
        ];
      }
      return empty(call);
    });
    await t.pumpWidget(
      app(UnifiedSearchPage(library: LocalMusicLibrary.device!)),
    );
    await t.enterText(find.byType(TextField), 'Q7');
    await t.pumpAndSettle();
    for (final icon in [Icons.repeat_rounded, Icons.bookmark_outline]) {
      await t.tap(find.byIcon(icon));
      await t.pumpAndSettle();

      expect(remote.remoteMode, false);
      remote.setRemoteMode(true);
    }
    expect(writes, ['playMoment', 'playMoment']);
  });
  testWidgets('a rejected local command keeps the active remote target', (
    t,
  ) async {
    await setup(t);
    await expectLater(
      player.startLocal(
        () async => throw PlatformException(code: 'unavailable'),
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(remote.remoteMode, isTrue);
  });
  testWidgets('podcast or radio while controlling PC', (t) async {
    await setup(t);
    final library = BroadcastLibrary.device!;
    await t.pumpWidget(
      app(
        EpisodeDetailPage(
          library: library,
          feed: const PodcastFeed(id: 'feed', title: 'Show'),
          episode: const PodcastEpisode(
            id: 'podcast:fixture',
            title: 'Episode',
            duration: Duration(seconds: 90),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Play').first);
    await t.pumpAndSettle();

    expect(writes, ['playEpisode']);
    expect(remote.remoteMode, false);
    remote.setRemoteMode(true);
    await playStation(
      library,
      player,
      const BroadcastStation(
        id: 'audit',
        name: 'Test',
        url: 'https://example.invalid/station',
      ),
    );
    await t.pump();

    expect(writes, ['playEpisode', 'playRadio']);
    expect(remote.remoteMode, false);
  });
}
