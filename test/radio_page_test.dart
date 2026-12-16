import 'dart:async';

import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/features/broadcast/radio_page.dart';
import 'package:echo_mobile/features/broadcast/recommended_stations.dart';
import 'package:echo_mobile/features/broadcast/station_tiles.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const broadcast = MethodChannel('app.echo.platform/broadcast');
  const playback = MethodChannel('app.echo.platform/playback');

  testWidgets(
    'plays a Guangzhou recommendation and shows a manually saved copy',
    (tester) async {
      final recommended = guangzhouStations.first;
      final player = PlayerController();
      addTearDown(player.dispose);
      final playCalls = <MethodCall>[];
      final page = GlobalKey<RadioPageState>();
      // 发现电台的分类格在推荐列表之前，用高视口让整页都建出来。
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      messenger.setMockMethodCallHandler(playback, (call) async {
        playCalls.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(broadcast, (call) async {
        if (call.method == 'stations') return [];
        expect(call.method, 'addStation');
        expect(call.arguments, {'name': '早间新闻', 'url': recommended.url});
        return [
          {
            'id': 'saved-news',
            'name': '早间新闻',
            'url': recommended.url,
            'genre': '',
            'favorite': false,
          },
        ];
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(broadcast, null);
        messenger.setMockMethodCallHandler(playback, null);
      });

      await tester.pumpWidget(
        PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationDelegates,
            home: Scaffold(
              body: RadioPage(key: page, library: BroadcastLibrary.device!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_bundledArt('assets/broadcast/news.webp'), findsWidgets);
      await tester.tap(find.text(stationTitle(recommended.name).name));
      await tester.pumpAndSettle();

      unawaited(page.currentState!.add());
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(SheetFrame),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '早间新闻');
      await tester.enterText(fields.at(1), recommended.url);
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('我的电台'), findsOneWidget);
      // A saved copy of a built-in stream keeps the bundled cover.
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('早间新闻'),
            matching: find.byType(StationRow),
          ),
          matching: _bundledArt('assets/broadcast/news.webp'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('早间新闻'));
      await tester.pumpAndSettle();
      expect(playCalls.map((call) => call.method), ['playRadio', 'playRadio']);
      expect(playCalls.map((call) => call.arguments['id']), [
        recommended.id,
        'saved-news',
      ]);
      expect(playCalls.map((call) => call.arguments['url']), [
        recommended.url,
        recommended.url,
      ]);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'browses a genre page by page and favorites a directory station',
    (tester) async {
      final player = PlayerController();
      addTearDown(player.dispose);
      final calls = <MethodCall>[];
      Map<String, Object?> station(int i) => {
        'id': 'jazz-$i',
        'name': 'Jazz $i',
        'url': 'https://jazz.test/$i',
        'genre': 'jazz',
        'favorite': false,
      };
      messenger.setMockMethodCallHandler(broadcast, (call) async {
        calls.add(call);
        return switch (call.method) {
          'stations' => [],
          'browseRadio' => {
            'stations': [
              for (var i = 0; i < 20; i++)
                station((call.arguments['page'] as int) * 20 + i),
            ],
            'hasNext': call.arguments['page'] == 0,
          },
          'favoriteStation' => [
            {...station(0), 'favorite': true},
          ],
          _ => throw StateError(call.method),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(broadcast, null));

      await tester.pumpWidget(
        PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationDelegates,
            home: Scaffold(body: RadioPage(library: BroadcastLibrary.device!)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('爵士'));
      await tester.pumpAndSettle();

      final browse = calls.where((c) => c.method == 'browseRadio').toList();
      expect(browse.single.arguments, {
        'tag': 'jazz',
        'countryCode': '',
        'page': 0,
      });
      expect(find.text('Jazz 0'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: find.text('Jazz 0'),
            matching: find.byType(StationRow),
          ),
          matching: find.byIcon(Icons.favorite_border_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        calls.lastWhere((c) => c.method == 'favoriteStation').arguments['url'],
        'https://jazz.test/0',
      );
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(
        calls
            .where((c) => c.method == 'browseRadio')
            .map((c) => c.arguments['page']),
        [0, 1],
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}

Finder _bundledArt(String asset) => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      switch (widget.image) {
        ResizeImage(imageProvider: AssetImage(:final assetName)) ||
        AssetImage(:final assetName) => assetName == asset,
        _ => false,
      },
);
