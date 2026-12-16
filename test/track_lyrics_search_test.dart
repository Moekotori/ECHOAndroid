import 'package:echo_mobile/features/lyrics/track_lyrics_search.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'editable search distinguishes a service error and labels a result',
    (tester) async {
      tester.view.physicalSize = const Size(390, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final queries = <(String, String)>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          home: TrackLyricsSearch(
            title: 'Wrong tags',
            artist: 'Unknown artist',
            search: (title, artist) async {
              queries.add((title, artist));
              if (queries.length == 1) {
                throw PlatformException(code: 'lyricsNetworkUnavailable');
              }
              return [
                LocalLyricsCandidate.fromMap({
                  'title': 'Correct title',
                  'artist': 'Artist',
                  'source': 'LRCLIB',
                  'album': 'Live album',
                  'durationMs': 196000,
                  'name': 'Lyrics.json',
                  'text': 'Lyrics',
                  'lossy': false,
                  'preview': {
                    'offsetMs': 0,
                    'synced': true,
                    'format': 'lrc',
                    'metadata': <String, String>{},
                    'lines': <Object>[],
                  },
                }),
              ];
            },
          ),
        ),
      );
      await tester.enterText(find.byType(TextFormField).first, 'Correct title');
      await tester.enterText(find.byType(TextFormField).last, '');
      await tester.tap(find.widgetWithText(FilledButton, 'Search'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Check your connection'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Search'));
      await tester.pumpAndSettle();
      expect(queries, [('Correct title', ''), ('Correct title', '')]);
      expect(
        find.text('LRCLIB · Live album · 3:16 · Line timing'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
