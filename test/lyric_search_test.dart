import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/unified_search_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a lyric hit starts the native track at the matched line', (
    tester,
  ) async {
    const library = MethodChannel('app.echo.platform/library');
    const playback = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    messenger.setMockMethodCallHandler(playback, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method != 'searchLyricWindow') return null;
      expect(call.arguments['query'], '还记得');
      expect(call.arguments['offset'], 0);
      return {
        'rows': [
          {
            'track': {
              'id': 'local-song',
              'title': 'Song',
              'artist': 'Band',
              'durationMs': 60000,
              'clipStartMs': 0,
              'clipEndMs': 0,
            },
            'line': '我还记得那天',
            'positionMs': 12345,
          },
        ],
      };
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(library, null);
      messenger.setMockMethodCallHandler(playback, null);
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: UnifiedSearchPage(library: LocalMusicLibrary.device!),
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Lyrics'));
    await tester.enterText(find.byType(TextField), '还记得');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我还记得那天', findRichText: true));
    await tester.pump();
    final play = calls.singleWhere((call) => call.method == 'play');
    expect(play.arguments['trackId'], 'local-song');
    expect(play.arguments['positionMs'], 12345);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
