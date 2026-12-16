import 'package:echo_mobile/features/broadcast/podcast_show_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('continue listening leaves a buffering episode playing', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const broadcast = MethodChannel('app.echo.platform/broadcast');
    const playback = MethodChannel('app.echo.platform/playback');
    const progress = EventChannel('app.echo.platform/broadcast/progress');
    const state = EventChannel('app.echo.platform/playback/state');
    const episode = {
      'id': 'podcast:episode',
      'title': 'Episode',
      'publishedMs': 0,
      'durationMs': 120000,
      'positionMs': 3000,
      'played': false,
    };
    var continued = 0;
    final commands = <String>[];
    messenger.setMockMethodCallHandler(playback, (call) async {
      commands.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(broadcast, (call) async {
      if (call.method == 'continueEpisode') {
        continued++;
        return episode;
      }
      return switch (call.method) {
        'feeds' => [
          {'id': 'feed', 'title': 'Show', 'author': 'Author'},
        ],
        'episodes' => {
          'episodes': [episode],
          'hasNext': false,
        },
        _ => throw MissingPluginException(call.method),
      };
    });
    messenger.setMockStreamHandler(
      progress,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    messenger.setMockStreamHandler(
      state,
      MockStreamHandler.inline(
        onListen: (_, sink) => sink.success({
          'trackId': 'podcast:episode',
          'title': 'Episode',
          'playing': false,
          'buffering': true,
          'positionMs': 3000,
          'durationMs': 120000,
          'speed': 1.0,
          'hasNext': false,
          'hasPrevious': false,
          'exclusive': false,
          'output': 'system',
        }),
      ),
    );
    final library = BroadcastLibrary.device!;
    final feed = (await library.feeds()).single;
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(broadcast, null);
      messenger.setMockMethodCallHandler(playback, null);
      messenger.setMockStreamHandler(progress, null);
      messenger.setMockStreamHandler(state, null);
    });
    await tester.pumpWidget(
      PlayerScope(
        player: player,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: PodcastShowPage(feed: feed, library: library),
        ),
      ),
    );
    await tester.pump();
    expect(player.buffering, isTrue);
    await tester.tap(find.text('Continue listening'));
    await tester.pump();
    expect(continued, 1);
    expect(commands, isEmpty);
  });
}
