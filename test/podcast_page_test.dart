import 'dart:async';

import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/broadcast/podcast_page.dart';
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
  const feedUrl = 'https://example.com/show.xml';
  const feed = {
    'id': 'feed-1',
    'title': '晚间节目',
    'author': '主播',
    'artwork': null,
  };

  testWidgets(
    'subscribing refreshes the grid, opens the show and plays an episode',
    (tester) async {
      final player = PlayerController();
      addTearDown(player.dispose);
      final page = GlobalKey<PodcastPageState>();
      var subscribed = false;
      final playCalls = <MethodCall>[];

      messenger.setMockMethodCallHandler(playback, (call) async {
        playCalls.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(broadcast, (call) async {
        switch (call.method) {
          case 'feeds':
            return subscribed ? [feed] : [];
          case 'subscribe':
            expect(call.arguments, {'url': feedUrl});
            subscribed = true;
            return feed;
          case 'episodes':
            return {
              'episodes': [
                {
                  'id': 'podcast:ep-1',
                  'title': '第一集',
                  'publishedMs': 0,
                  'durationMs': 30 * 60 * 1000,
                  'positionMs': 0,
                  'played': false,
                  'description': '这一期聊聊夜晚的城市。',
                },
              ],
              'hasNext': false,
            };
        }
        return null;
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
              body: PodcastPage(key: page, library: BroadcastLibrary.device!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      unawaited(page.currentState!.add());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(SheetFrame),
          matching: find.byType(TextField),
        ),
        feedUrl,
      );
      await tester.pump();
      await tester.tap(find.text('订阅'));
      await tester.pumpAndSettle();

      // The new show opens with its episodes.
      expect(find.text('晚间节目'), findsWidgets);
      // Tapping the row opens the episode detail with its show notes.
      await tester.tap(find.text('第一集'));
      await tester.pumpAndSettle();
      expect(find.text('单集介绍'), findsOneWidget);
      expect(find.text('这一期聊聊夜晚的城市。'), findsOneWidget);
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(playCalls.map((call) => call.method), ['playEpisode']);
      expect(playCalls.single.arguments['id'], 'podcast:ep-1');
      expect(player.track, isNull, reason: 'the sample player has no native');

      // Back on the show, the row's play button plays without opening it.
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('播放 第一集'));
      await tester.pumpAndSettle();
      expect(playCalls.map((call) => call.method), [
        'playEpisode',
        'playEpisode',
      ]);
      expect(find.text('单集介绍'), findsNothing);

      // Back on the list, the subscription is in the grid.
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.text('晚间节目'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('recommends top shows and subscribes from a genre chart', (
    tester,
  ) async {
    final player = PlayerController();
    addTearDown(player.dispose);
    final calls = <MethodCall>[];
    final subscribed = <String>[];
    Map<String, Object?> show(String id, String title) => {
      'id': id,
      'title': title,
      'author': '作者 $id',
      'feedUrl': 'https://feeds.test/$id.xml',
      'artwork': null,
      'genre': '',
    };
    messenger.setMockMethodCallHandler(broadcast, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'feeds':
          return [
            for (final url in subscribed)
              {
                'id': 'feed:$url',
                'title': '订阅 $url',
                'author': '',
                'artwork': null,
                'url': url,
              },
          ];
        case 'topPodcasts':
          return call.arguments['genre'] == ''
              ? [show('a', '热门一号'), show('b', '热门二号')]
              : [show('t1', '科技节目')];
        case 'subscribe':
          subscribed.add(call.arguments['url'] as String);
          return {
            'id': 'feed:${call.arguments['url']}',
            'title': '科技节目',
            'author': '',
            'artwork': null,
            'url': call.arguments['url'],
          };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(broadcast, null));

    await tester.pumpWidget(
      PlayerScope(
        player: player,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: Scaffold(body: PodcastPage(library: BroadcastLibrary.device!)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('热门播客'), findsOneWidget);
    expect(find.text('热门一号'), findsOneWidget);
    expect(calls.firstWhere((c) => c.method == 'topPodcasts').arguments, {
      'genre': '',
      'country': 'cn',
    });

    await tester.tap(find.text('科技'));
    await tester.pumpAndSettle();
    expect(
      calls.lastWhere((c) => c.method == 'topPodcasts').arguments['genre'],
      '1318',
    );
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(subscribed, ['https://feeds.test/t1.xml']);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('explains why a subscription failed', (tester) async {
    final player = PlayerController();
    addTearDown(player.dispose);
    final page = GlobalKey<PodcastPageState>();
    final attempts = <String>[];
    messenger.setMockMethodCallHandler(broadcast, (call) async {
      switch (call.method) {
        case 'feeds':
          return [];
        case 'topPodcasts':
          return [
            {
              'id': 'x',
              'title': '受限节目',
              'author': '',
              'feedUrl': 'https://feed.blocked.test/x',
              'artwork': null,
              'genre': '',
            },
          ];
        case 'subscribe':
          final url = call.arguments['url'] as String;
          attempts.add(url);
          // The platform reports web pages as notFeed, page links as noPublicFeed.
          throw PlatformException(
            code: url.contains('xiaoyuzhoufm')
                ? 'podcastNoPublicFeed'
                : url.contains('limit')
                ? 'podcastLimit'
                : 'podcastNotFeed',
          );
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(broadcast, null));

    await tester.pumpWidget(
      PlayerScope(
        player: player,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: ToastHost(
            bottom: 0,
            child: Scaffold(
              body: PodcastPage(key: page, library: BroadcastLibrary.device!),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A directory show whose feed answers with a web page blames the network, not the address.
    await tester.tap(find.text('受限节目'));
    await tester.pumpAndSettle();
    expect(attempts, isEmpty);
    await tester.tap(find.text('订阅并打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('节目源在当前网络下暂时读不到，请稍后或换个网络再试'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    unawaited(page.currentState!.add());
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(SheetFrame),
      matching: find.byType(TextField),
    );
    Future<void> submit(String text) async {
      await tester.enterText(field, text);
      await tester.pump();
      await tester.tap(find.text('订阅'));
      await tester.pumpAndSettle();
    }

    // Obvious non-addresses stay local; scheme-less and page links go to the platform.
    await submit('not an address');
    expect(find.text('这不是有效的网址，请粘贴完整的 RSS 地址'), findsOneWidget);
    expect(attempts, ['https://feed.blocked.test/x']);
    await submit('www.xiaoyuzhoufm.com/podcast/abc');
    expect(find.text('这个链接没有公开的 RSS，可以在搜索里按节目名查找订阅'), findsOneWidget);
    await submit('example.com/index.html');
    expect(find.text('这个地址不是 RSS 播客源，请确认粘贴的是 RSS 地址'), findsOneWidget);
    await submit('example.com/limit.xml');
    expect(find.text('最多订阅 100 个播客，请先取消一些订阅'), findsOneWidget);
    expect(attempts.skip(1), [
      'www.xiaoyuzhoufm.com/podcast/abc',
      'example.com/index.html',
      'example.com/limit.xml',
    ]);
    // The sheet stays open for another try.
    expect(find.byType(SheetFrame), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
