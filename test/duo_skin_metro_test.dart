import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/metro_player.dart';
import 'package:echo_mobile/features/player/metro_route_view.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _song = {
  'trackId': 'sample',
  'title': 'Current track',
  'artist': 'Artist',
  'queueRevision': 5,
  'queueIndex': 0,
  'playing': false,
  'buffering': false,
  'positionMs': 3000,
  'durationMs': 180000,
  'speed': 1.0,
  'hasNext': true,
  'hasPrevious': false,
  'exclusive': false,
  'output': 'system',
};

/// 没有时间轴的静态歌词：`at` 为负，上屏给地铁套一条合成时间轴。
final _staticLyrics = [
  for (var i = 0; i < 12; i++)
    LyricLine(const Duration(milliseconds: -1), 'Line ${i + 1}'),
];

/// 照 duo_display_test 的双屏夹具：mock 播放事件流、方法通道与全局 duoBridge，
/// 把只读的播放页挂在 SettingsScope + PlayerScope + MaterialApp 里。
Future<void> mount(
  WidgetTester tester, {
  required Future<List<LyricLine>> Function(String) load,
  Map<String, Object> prefs = const {},
  Size size = const Size(833, 468),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  final messenger = tester.binding.defaultBinaryMessenger;
  const events = EventChannel('app.echo.platform/playback/state');
  const methods = MethodChannel('app.echo.platform/playback');
  final local = ValueNotifier(true);
  messenger.setMockStreamHandler(
    events,
    MockStreamHandler.inline(
      onListen: (_, listener) {
        listener.success(_song);
      },
    ),
  );
  messenger.setMockMethodCallHandler(methods, (call) async {
    if (call.method == 'queueSnapshot') {
      return {
        'revision': 5,
        'items': [
          {'id': 'sample', 'title': 'Current track', 'durationMs': 180000},
        ],
      };
    }
    return null;
  });
  messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
    final type = (raw as Map)['type'] as String;
    if (type == 'status') return {'available': true};
    return true;
  });
  final player = PlayerController(playback: LocalPlayback.device!);
  final session = DuoSession(
    player: player,
    playback: LocalPlayback.device!,
    output: local,
    isLocal: () => local.value,
    onDisplay: (_) {},
    onFailure: () => fail('Duo startup failed'),
    outputInfo: () => null,
    signalPath: () => null,
    l10n: () => null,
  );
  final options = PlayerOptions(
    player: player,
    targets: const [CastTarget.local],
    duo: session,
  );
  final settings = SettingsController();
  if (prefs.isNotEmpty) settings.setAll(prefs);
  addTearDown(() {
    DuoUpperLink.instance.reset();
    session.dispose();
    local.dispose();
    options.dispose();
    player.dispose();
    settings.dispose();
    messenger.setMockStreamHandler(events, null);
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
    debugDefaultTargetPlatformOverride = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
  await tester.pumpWidget(
    SettingsScope(
      settings: settings,
      child: PlayerScope(
        player: player,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: PlayerPage(
            displayOnly: true,
            config: PlayerPageConfig(
              options: options,
              onOpenLink: () {},
              lyrics: (track) => load(track.id),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 550));
}

void main() {
  testWidgets(
    'metro skin mounts a read-only route view without any control widgets',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '地铁线路'},
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(MetroRouteView), findsOneWidget);
      // 作者的整页播放器及其控件都不出现。
      expect(find.byType(MetroPlayer), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Slider), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      // 触摸与拖动都落进空回调，不发出任何命令。
      await tester.tapAt(const Offset(400, 250));
      await tester.dragFrom(const Offset(400, 300), const Offset(0, 120));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'static lyrics ride the synthetic timeline; a page flips four lines',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '地铁线路'},
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      int line() =>
          tester.widget<MetroRouteView>(find.byType(MetroRouteView)).clock.value;
      expect(line(), 0);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump();
      expect(line(), 4);
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      await tester.pump();
      expect(line(), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'metro skin fills a 1920x1080 upper screen without overflow',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '地铁线路'},
        size: const Size(1920, 1080),
      );
      expect(find.byType(MetroRouteView), findsOneWidget);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
