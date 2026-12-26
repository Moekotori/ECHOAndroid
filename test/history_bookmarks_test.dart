import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/history/history_timeline.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/track_bookmarks.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Player extends PlayerController {
  @override
  Duration get duration => const Duration(minutes: 2);
  @override
  Duration get position => const Duration(milliseconds: 12345);
}

void main() {
  const library = MethodChannel('app.echo.platform/library');
  const playback = MethodChannel('app.echo.platform/playback');
  final now = DateTime(2026, 12, 26, 9);
  late _Player player;

  Future<void> open(
    WidgetTester t,
    Widget child,
    Future<Object?> Function(MethodCall) onCall,
  ) async {
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(library, onCall);
    bus.setMockMethodCallHandler(playback, onCall);
    await t.binding.setSurfaceSize(const Size(390, 820));
    addTearDown(() async {
      bus.setMockMethodCallHandler(library, null);
      bus.setMockMethodCallHandler(playback, null);
      player.dispose();
      await t.binding.setSurfaceSize(null);
    });
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: echoTheme(Brightness.light),
        home: PlayerScope(
          player: player,
          child: ToastHost(bottom: 0, child: Scaffold(body: child)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  setUp(() => player = _Player());

  testWidgets(
    'event 41 with the same timestamp is reachable and only that event is removed',
    (t) async {
      final deleted = <int>[];
      await open(
        t,
        CustomScrollView(
          slivers: [
            HistoryTimeline(source: const DeviceListeningHistory(), now: now),
          ],
        ),
        (call) async {
          final args = call.arguments as Map;
          if (call.method == 'deleteListeningEvent') {
            deleted.add(args['id'] as int);
            return null;
          }
          expect(call.method, 'listeningEvents');
          final cursor = args['beforeId'] as int?;
          if (cursor != null) {
            expect(cursor, 2);
            expect(args['beforeTime'], now.millisecondsSinceEpoch);
          }
          return [
            for (var id = (cursor ?? 42) - 1; id > 0; id--)
              if (!deleted.contains(id))
                {
                  'trackId': 'same',
                  'id': id,
                  'title': 'Song',
                  'artist': 'Artist',
                  'playedAt': now.millisecondsSinceEpoch,
                  'listenedMs': 45000,
                  'durationMs': 60000,
                },
          ];
        },
      );
      await t.scrollUntilVisible(
        find.text('Load more'),
        540,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('Load more'));
      await t.pumpAndSettle();
      final last = find.byKey(const ValueKey(1));
      await t.ensureVisible(last);
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(of: last, matching: find.byTooltip('More actions')),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Delete this listen'));
      await t.pumpAndSettle();
      expect(deleted, isEmpty);
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(deleted, [1]);
      expect(last, findsNothing);
      expect(find.byKey(const ValueKey(2)), findsOneWidget);
    },
  );

  testWidgets(
    'history exports only the selected date range and literal search text',
    (t) async {
      final exports = <Map>[];
      await open(
        t,
        CustomScrollView(
          slivers: [
            HistoryTimeline(source: const DeviceListeningHistory(), now: now),
          ],
        ),
        (call) async {
          if (call.method == 'exportListeningEvents') {
            exports.add(call.arguments as Map);
            return 0;
          }
          expect(call.method, 'listeningEvents');
          return [];
        },
      );
      await t.enterText(find.byType(TextField), '  10%_  ');
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('All time'));
      await t.pumpAndSettle();
      await t.tap(find.text('7 days'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('More actions'));
      await t.pumpAndSettle();
      await t.tap(find.text('Export filtered history as Markdown'));
      await t.pumpAndSettle();
      expect(exports.single['query'], '10%_');
      expect(exports.single['range'], 'week');
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('point bookmark add, rename, play and delete preserve identity', (
    t,
  ) async {
    const key = 'track:12345';
    String? label;
    var plays = 0;
    await open(
      t,
      ListView(
        children: [
          TrackBookmarks(player: player, trackId: 'track', enabled: true),
        ],
      ),
      (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'trackBookmarks':
            return [
              if (label != null)
                {'id': key, 'positionMs': 12345, 'label': label},
            ];
          case 'editTrackBookmark':
            expect(args['id'], 'track');
            expect(args['positionMs'], 12345);
            expect(args['bookmarkId'], label == null ? null : key);
            expect(args['expectedLabel'], label);
            label = args['label'] as String?;
            return null;
          case 'playMoment':
            expect(args['id'], key);
            plays++;
            return null;
          default:
            fail('Unexpected method ${call.method}');
        }
      },
    );
    for (final name in ['Start', 'Chorus']) {
      await t.tap(
        label == null
            ? find.text('Save playback bookmark')
            : find.byTooltip('Rename bookmark'),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField), name);
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    }
    await t.tap(find.text('Chorus'));
    await t.pumpAndSettle();
    expect(plays, 1);
    await t.tap(find.byTooltip('Delete bookmark'));
    await t.pumpAndSettle();
    expect(label, 'Chorus');
    await t.tap(find.widgetWithText(TextButton, 'Delete bookmark'));
    await t.pumpAndSettle();
    expect(label, isNull);
    expect(find.text('Chorus'), findsNothing);
  });
}
