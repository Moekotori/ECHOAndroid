import 'dart:async';

import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/broadcast/broadcast_screens.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('app.echo.platform/broadcast');
  const saved = {
    'id': 'saved',
    'name': '清晨爵士',
    'genre': 'Jazz',
    'url': 'https://audio.example.org/morning',
    'favorite': true,
  };
  const show = {
    'title': '海边漫步',
    'author': '小满',
    'id': 'show',
    'feedUrl': 'https://radio.example.org/ocean.xml',
  };
  final input = find.byType(TextField);
  final form = find.descendant(of: find.byType(SheetFrame), matching: input);

  Future<PageMemory> mount(
    WidgetTester t,
    Widget child,
    Future<Object?> Function(MethodCall) handle,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final bus = t.binding.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(channel, handle);
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
    const progress = EventChannel('app.echo.platform/broadcast/progress');
    bus.setMockStreamHandler(
      progress,
      MockStreamHandler.inline(onListen: (_, sink) {}),
    );
    addTearDown(() => bus.setMockStreamHandler(progress, null));
    final player = PlayerController();
    addTearDown(player.dispose);
    final memory = PageMemory();
    await t.pumpWidget(
      PageMemoryScope(
        memory: memory,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: echoTheme(Brightness.light),
            home: Scaffold(body: ToastHost(bottom: 0, child: child)),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return memory;
  }

  Future<void> search(WidgetTester t, String value) async {
    await t.enterText(input, value);
    await t.pump(const Duration(milliseconds: 380));
    await t.pumpAndSettle();
  }

  testWidgets(
    'saved stations stay usable while searching a duplicate or a failing directory',
    (t) async {
      await mount(t, RadioScreen(library: BroadcastLibrary.device!), (c) async {
        if (c.method == 'stations') return [saved];
        if (c.method == 'searchRadio') {
          if (c.arguments['query'] == 'jazz') {
            throw PlatformException(code: 'network');
          }
          return [
            {...saved, 'name': '同一地址'},
            {...saved, 'url': 'https://example.org/b', 'name': '晚间爵士'},
          ];
        }
        return null;
      });
      await search(t, '爵士');
      expect(find.text('清晨爵士'), findsOneWidget);
      expect(find.text('同一地址'), findsNothing);
      expect(find.text('晚间爵士'), findsOneWidget);
      await search(t, 'jazz');
      expect(find.text('清晨爵士'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
    },
  );

  testWidgets(
    'pasted stream stays local, focuses name and saves once with a landscape keyboard',
    (t) async {
      const url = 'https://audio.example.org/radio?demo=yes';
      final pending = Completer<Object?>();
      final writes = <MethodCall>[];
      var searches = 0;
      final memory = await mount(
        t,
        RadioScreen(library: BroadcastLibrary.device!),
        (c) async {
          if (c.method == 'searchRadio') searches++;
          if (c.method == 'addStation') {
            writes.add(c);
            return pending.future;
          }
          return [];
        },
      );
      await search(t, url);
      expect(searches, 0);
      expect(memory.read<String>('radio/query'), isNull);
      await t.tap(find.text('用这个地址添加电台'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(form.last).controller!.text, url);
      await t.tap(form.last);
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('请输入电台名称'), findsOneWidget);
      expect(t.widget<TextField>(form.first).focusNode!.hasFocus, isTrue);
      t.view.physicalSize = const Size(844, 390);
      t.view.viewInsets = const FakeViewPadding(bottom: 215);
      await t.pumpAndSettle();
      await t.enterText(form.first, '海岸电台');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('保存').hitTestable(), findsOneWidget);
      await t.tap(find.text('保存'));
      await t.tap(find.text('保存'));
      await t.pump();
      expect(writes.single.arguments, {'name': '海岸电台', 'url': url});
      pending.complete([
        {...saved, 'name': '海岸电台', 'url': url},
      ]);
      t.view.resetViewInsets();
      t.view.physicalSize = const Size(390, 844);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(find.text('海岸电台'), findsOneWidget);
    },
  );

  testWidgets(
    'podcast artwork and pasted links can be dismissed without subscribing or sending links to search',
    (t) async {
      final calls = <String>[];
      final memory = await mount(
        t,
        PodcastScreen(library: BroadcastLibrary.device!),
        (c) async {
          calls.add(c.method);
          return c.method == 'topPodcasts' ? [show] : [];
        },
      );
      await t.tap(find.text('海边漫步'));
      await t.pumpAndSettle();
      expect(find.text('订阅并打开'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await search(t, '猫');
      expect(find.text('再输入一个字，就能搜索播客目录'), findsOneWidget);
      const address = 'https://audio.example.org/feed.xml?demo=1';
      await search(t, address);
      expect(memory.read<String>('podcasts/query'), isNull);
      await t.tap(find.text('用这个链接订阅播客'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(form).controller!.text, address);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, address);
      expect(calls, isNot(contains('subscribe')));
      expect(calls, isNot(contains('searchPodcasts')));
    },
  );

  testWidgets(
    'previous directory responses are ignored as soon as the query changes',
    (t) async {
      final first = Completer<Object?>();
      await mount(t, PodcastScreen(library: BroadcastLibrary.device!), (
        c,
      ) async {
        if (c.method != 'searchPodcasts') return [];
        if (c.arguments['term'] == '旧词') return first.future;
        return [show];
      });
      await t.enterText(input, '旧词');
      await t.pump(const Duration(milliseconds: 360));
      await t.enterText(input, '海边');
      first.complete([
        {...show, 'title': '旧结果'},
      ]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 140));
      expect(find.text('旧结果'), findsNothing);
      await t.pump(const Duration(milliseconds: 240));
      await t.pumpAndSettle();
      expect(find.text('海边漫步'), findsOneWidget);
    },
  );

  testWidgets(
    'a saved stream is recognized before and after adding the protocol',
    (t) async {
      final calls = <String>[];
      await mount(t, RadioScreen(library: BroadcastLibrary.device!), (c) async {
        calls.add(c.method);
        return c.method == 'stations' ? [saved] : [];
      });
      await search(t, 'audio.example.org/morning');
      expect(find.text('已保存这个电台'), findsOneWidget);
      expect(find.text('清晨爵士'), findsOneWidget);
      expect(find.text('用这个地址添加电台'), findsNothing);
      await search(t, '//audio.example.org/evening');
      await t.tap(find.text('用这个地址添加电台'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(form.last).controller!.text,
        'https://audio.example.org/evening',
      );
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      await search(t, 'nas:8080/radio?demo=1');
      expect(find.text('用这个地址添加电台'), findsOneWidget);
      expect(calls, ['stations']);
      await search(t, 'FM 98.1');
      expect(calls.last, 'searchRadio');
    },
  );

  testWidgets(
    'a feed already in subscriptions appears once and opens without another write',
    (t) async {
      final calls = <String>[];
      final terms = <String>[];
      await mount(t, PodcastScreen(library: BroadcastLibrary.device!), (
        c,
      ) async {
        calls.add(c.method);
        switch (c.method) {
          case 'feeds':
            return [
              {...show, 'url': show['feedUrl']},
            ];
          case 'searchPodcasts':
            return [show];
          case 'episodes':
            final String term = c.arguments['query'];
            terms.add(term);
            return {
              'episodes': [
                if (term.isEmpty)
                  {
                    'id': 'e1',
                    'title': '潮汐和远方',
                    'publishedMs': 0,
                    'durationMs': 1355000,
                    'positionMs': 0,
                    'played': false,
                  },
              ],
              'hasNext': false,
            };
          default:
            return [];
        }
      });
      await search(t, '海边');
      expect(find.text('海边漫步'), findsOneWidget);
      await search(t, show['feedUrl']!);
      await t.tap(find.text('打开已订阅的节目'));
      await t.pumpAndSettle();
      expect(find.text('潮汐和远方'), findsOneWidget);
      await search(t, '晚霞');
      await t.tap(find.text('清除搜索'));
      await t.pumpAndSettle();
      expect(find.text('潮汐和远方'), findsOneWidget);
      expect(terms, ['', '晚霞', '']);
      expect(calls.where((c) => c == 'searchPodcasts'), hasLength(1));
      expect(calls, isNot(contains('subscribe')));
    },
  );

  testWidgets('late initial feeds cannot undo a confirmed subscription', (
    t,
  ) async {
    final pending = Completer<Object?>();
    var reads = 0, writes = 0;
    final feed = {...show, 'url': show['feedUrl']};
    await mount(t, PodcastScreen(library: BroadcastLibrary.device!), (c) async {
      switch (c.method) {
        case 'feeds':
          if (++reads == 1) return pending.future;
          return [feed];
        case 'topPodcasts':
          return [show];
        case 'subscribe':
          writes++;
          return feed;
        case 'episodes':
          return {'episodes': [], 'hasNext': false};
        default:
          return [];
      }
    });
    await t.tap(find.text('海边漫步'));
    await t.pumpAndSettle();
    expect(writes, 0);
    await t.tap(find.text('订阅并打开'));
    await t.pumpAndSettle();
    expect(writes, 1);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    pending.complete([]);
    await t.pumpAndSettle();
    await search(t, show['feedUrl']!);
    expect(find.text('打开已订阅的节目'), findsOneWidget);
  });
}
