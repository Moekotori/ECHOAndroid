import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/library_care.dart';
import 'package:echo_mobile/features/library/library_care_page.dart';
import 'package:echo_mobile/features/library/playlist_subscription_page.dart';
import 'package:echo_mobile/features/library/playlist_subscription_sync.dart';
import 'package:echo_mobile/features/library/subscription_feeds.dart';
import 'package:echo_mobile/features/lyrics/ai_lyrics_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('app.echo.platform/library');
  testWidgets(
    'AI lyrics, library cleanup and subscription controls fit a phone',
    (t) async {
      final settings = SettingsController();
      final player = PlayerController();
      final remote = RemoteController();
      final plugins = PluginController(player: player);
      final sync = PlaylistSubscriptionSync(SubscriptionFeeds(remote, plugins));
      addTearDown(() {
        sync.dispose();
        plugins.dispose();
        remote.dispose();
        player.dispose();
        settings.dispose();
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      final key = GlobalKey();
      final requests = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        requests.add(call.method);
        if (call.method == 'manageLyricModels') {
          return {'status': 'ready', 'cacheBytes': 1752000};
        }
        if (call.method == 'lyricAlignmentStatus') return 'ready';
        if (call.method == 'collection') {
          return {
            'total': 5,
            'entries': [
              for (int i = 0; i < 5; i++)
                {
                  'id': '$i',
                  'title': 'Test $i',
                  'subtitle': 'Echo',
                  'count': 1,
                  'track': {
                    'id': '$i',
                    'title': 'Test ${i == 4 ? 3 : i}',
                    'artist': 'Echo',
                    'durationMs': 60000,
                    'clipStartMs': 0,
                    'clipEndMs': 0,
                  },
                },
            ],
          };
        }
        if (call.method == 'inspectLibraryTrack') {
          final i = int.parse(call.arguments['trackId'] as String);
          return {
            'revision': 'check',
            'lines': i == 0 ? 0 : 5,
            'words': i > 2 ? 5 : 0,
            'timed': i > 1 ? 5 : 0,
            'edited': false,
            'protected': i == 4,
            'artwork': i > 1,
          };
        }
        if (call.method == 'playlistSubscriptions') {
          return [
            for (int i = 1; i <= 2; i++)
              {
                'key': i,
                'version': 1,
                'playlistId': 'local:1',
                'playlistName': '收藏夹',
                'kind': i == 1 ? 'folder' : 'pc',
                'account': 'pc',
                'sourceId': 'test',
                'label': i == 1 ? 'Music/Acoustic' : '电脑 · 通勤歌单',
                'automatic': i == 1,
                'revision': 1,
                'lastRun': 1798848000000,
                'status': i == 1 ? 'ok' : 'partial',
                'added': i,
                'removed': 0,
                'missed': i == 1 ? 0 : 3,
                'kept': 1,
              },
          ];
        }
        return null;
      });
      Future<void> page(Widget child) async {
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: echoTheme(Brightness.dark),
              locale: const Locale('zh'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: appLocalizationDelegates,
              builder: (_, child) => SettingsScope(
                settings: settings,
                child: SubscriptionScope(sync: sync, child: child!),
              ),
              home: child,
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await page(const AiLyricsPage());
      expect(find.text('AI 歌词 Beta'), findsWidgets);
      expect(find.text('自动补全逐字时间'), findsOneWidget);
      await t.tap(find.text('自动补全逐字时间'));
      await t.pumpAndSettle();
      expect(settings.flag('aiLyricsTiming'), true);
      await t.tap(find.byTooltip('播放逐字预览'));
      await t.pump(const Duration(milliseconds: 420));
      expect(find.byTooltip('暂停逐字预览'), findsOneWidget);
      await t.tap(find.byTooltip('暂停逐字预览'));
      await t.pumpAndSettle();
      expect(find.byTooltip('播放逐字预览'), findsOneWidget);
      final wave = find.byKey(const ValueKey('ai-lyrics-waveform'));
      final rect = t.getRect(wave);
      await t.dragFrom(
        rect.centerLeft + const Offset(8, 0),
        Offset(rect.width - 8, 0),
      );
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.replay_rounded), findsOneWidget);
      expect(requests, equals(['manageLyricModels']));
      await page(const LibraryCarePage());
      await t.tap(find.text('检查缺项'));
      await t.pumpAndSettle();
      void expectCount(CareIssue issue, int count) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey(issue)),
            matching: find.text('$count'),
          ),
          findsOneWidget,
        );
      }

      expectCount(CareIssue.duplicate, 1);
      expectCount(CareIssue.lyrics, 1);
      expectCount(CareIssue.mismatch, 0);
      await t.tap(find.byKey(const ValueKey(CareIssue.lyrics)));
      await t.pumpAndSettle();
      expect(find.text('Test 0'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expectCount(CareIssue.lyrics, 1);
      expect(requests, isNot(contains('applyLibraryCare')));
      await t.tap(find.text('查找补全建议'));
      await t.pumpAndSettle();
      expect(find.text('补齐标签'), findsOneWidget);
      expect(find.text('本次检查 5 首'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey(CareIssue.mismatch)));
      await t.pumpAndSettle();
      await t.tap(find.text('查找补全建议'));
      await t.pumpAndSettle();
      expect(find.text('本次检查 5 首'), findsOneWidget);
      expect(
        t
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'AI 校准逐字时间'),
            )
            .value,
        true,
      );
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      await page(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  openPlaylistSubscriptions(context, 'local:1', '收藏夹'),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Music/Acoustic'), findsOneWidget);
      expect(find.text('自动同步'), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
