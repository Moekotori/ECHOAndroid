import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/offline_center_page.dart';
import 'package:echo_mobile/features/history/history_timeline.dart';
import 'package:echo_mobile/features/library/playlist_history.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const library = MethodChannel('app.echo.platform/library');
  const cloud = MethodChannel('app.echo.platform/cloud');
  final field = find.byType(TextField);

  void mock(
    MethodChannel channel,
    Future<Object?> Function(MethodCall) handle,
  ) {
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(channel, handle);
    addTearDown(() => bus.setMockMethodCallHandler(channel, null));
  }

  Future<void> mount(WidgetTester t, Widget child) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final player = PlayerController();
    addTearDown(player.dispose);
    await t.pumpWidget(
      PlayerScope(
        player: player,
        child: MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: echoTheme(Brightness.light),
          home: child,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'retry one offline source, filter and refresh without losing working files',
    (t) async {
      var servers = 0, reads = 0;
      String? played;
      mock(cloud, (c) async {
        if (++servers == 1) throw PlatformException(code: 'network');
        return {
          'entries': [
            {'kind': 'navidrome', 'id': 'home', 'name': '家里的音乐'},
          ],
        };
      });
      mock(library, (c) async {
        if (c.method == 'playOfflineDownload') {
          played = c.arguments['id'];
          return null;
        }
        expect(c.method, 'offlineDownloads');
        if (++reads == 2) throw PlatformException(code: 'unavailable');
        return [
          for (var i = 0; i < 20; i++)
            {
              'id': '$i',
              'source': i.isOdd ? 'pc' : 'network',
              'name': i == 17 ? '安和桥' : '歌曲 $i',
            },
        ];
      });
      await mount(t, const OfflineCenterPage());
      expect(find.text('歌曲 0'), findsOneWidget);
      await tap(t, find.text('重试'));
      expect((reads, servers), (1, 2));
      expect(find.text('家里的音乐'), findsOneWidget);
      await t.enterText(field, '电脑曲库');
      await t.pumpAndSettle();
      expect(find.text('歌曲 0'), findsNothing);
      expect(find.text('歌曲 1'), findsOneWidget);
      await t.enterText(field, '安和');
      await t.pumpAndSettle();
      await tap(t, find.bySemanticsLabel('刷新离线中心'));
      expect((reads, servers), (2, 3));
      expect(find.text('无法读取离线文件列表'), findsOneWidget);
      await tap(t, find.text('安和桥'));
      expect(played, '17');
      await t.enterText(field, '没有这首');
      await t.pumpAndSettle();
      expect(find.text('已加载的项目中没有匹配结果'), findsOneWidget);
      await t.enterText(field, '安和');
      await t.pumpAndSettle();
      await tap(t, find.text('重试'));
      expect((reads, servers), (3, 3));
      expect(t.widget<TextField>(field).controller!.text, '安和');
      await t.enterText(field, '无结果');
      await t.pumpAndSettle();
      await tap(t, find.text('清除搜索'));
      expect(find.text('家里的音乐'), findsOneWidget);
    },
  );

  testWidgets(
    'playlist history recovers from read errors and cancellation leaves the record alone',
    (t) async {
      var reads = 0;
      mock(library, (c) async {
        expect(c.method, 'playlistHistory');
        if (++reads <= 2) throw PlatformException(code: 'read');
        return [
          {
            'event': 1,
            'time': 1,
            'title': '散步',
            'reason': 'delete',
            'count': 24,
            'changed': false,
          },
        ];
      });
      await mount(t, const PlaylistHistoryPage());
      for (var i = 0; i < 2; i++) {
        expect(find.text('无法读取最近的歌单操作'), findsOneWidget);
        await tap(t, find.text('重试'));
      }
      expect(find.text('散步'), findsOneWidget);
      await tap(t, find.byTooltip('永久删除'));
      await tap(t, find.text('取消'));
      expect(find.text('散步'), findsOneWidget);
      expect(reads, 3);
    },
  );

  testWidgets(
    'widening the date range preserves history search through retry',
    (t) async {
      final now = DateTime(2026, 12, 26, 14);
      final requests = <(String, String)>[];
      var fail = false;
      mock(library, (c) async {
        final String range = c.arguments['range'];
        final String term = c.arguments['query'];
        requests.add((range, term));
        if (fail) throw PlatformException(code: 'unavailable');
        return [
          if (range == 'all')
            {
              'trackId': 'one',
              'id': 1,
              'title': '成都',
              'artist': '赵雷',
              'playedAt': now
                  .subtract(const Duration(days: 18))
                  .millisecondsSinceEpoch,
              'listenedMs': 84000,
              'durationMs': 183000,
            },
        ];
      });
      await mount(
        t,
        Scaffold(
          body: CustomScrollView(
            slivers: [
              HistoryTimeline(source: const DeviceListeningHistory(), now: now),
            ],
          ),
        ),
      );
      await t.enterText(field, '成都');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      await tap(t, find.text('全部'));
      await tap(t, find.text('近 7 天'));
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      fail = true;
      await tap(t, find.text('查看全部日期'));
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      expect(requests.last, ('all', '成都'));
      fail = false;
      await tap(t, find.text('重试'));
      expect(requests.last, ('all', '成都'));
      expect(t.widget<TextField>(field).controller!.text, '成都');
      expect(find.text('赵雷'), findsOneWidget);
    },
  );
}
