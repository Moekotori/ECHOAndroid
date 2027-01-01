import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/phosphor/phosphor_cover.dart';
import 'package:echo_mobile/features/lyrics/phosphor/phosphor_crt.dart';
import 'package:echo_mobile/features/lyrics/phosphor/phosphor_spectrum.dart';
import 'package:echo_mobile/features/lyrics/phosphor/phosphor_tail.dart';
import 'package:echo_mobile/features/player/phosphor_controls.dart';
import 'package:echo_mobile/features/player/phosphor_player.dart';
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

/// 静态歌词要足够长：`cat lyrics.txt` 的列表得能滚出一屏以上。
final _staticLyrics = [
  for (var i = 0; i < 40; i++)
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
    'phosphor skin mounts a read-only terminal without any control widgets',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '终端'},
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(PhosphorScreen), findsOneWidget);
      expect(find.byType(PhosphorCover), findsOneWidget);
      expect(find.byType(PhosphorSpectrum), findsOneWidget);
      expect(find.byType(PhosphorTail), findsOneWidget);
      // 作者的整页播放器、功能键行与状态行都不出现。
      expect(find.byType(PhosphorPlayer), findsNothing);
      expect(find.byType(PhosphorControls), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Slider), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'static lyrics render as cat lyrics.txt and scroll a page per flip',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '终端'},
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      // 静态歌词走作者的 `cat lyrics.txt` 列表分支。
      expect(find.textContaining('cat lyrics.txt'), findsOneWidget);
      // 荧屏通电动画（680ms）走完后，作者把内容从变换包装里换出来重挂一次；
      // 先走完它再取列表，之后列表状态不再重建。
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      final scrollable = find.byType(Scrollable);
      expect(scrollable, findsOneWidget);
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final after = tester.state<ScrollableState>(scrollable).position.pixels;
      expect(after, greaterThan(0));
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        lessThan(after),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phosphor skin enlarges the cover and stacks the track info under it',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '终端'},
      );
      // Let the type-on finish so the texts can be found whole: the first
      // frame only stamps the ticker's start, the second one moves it.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      final cover = tester.getRect(find.byType(PhosphorCover));
      // 160 was the size it had beside the info; now the cover takes what
      // the left column leaves above the info and the spectrum.
      expect(cover.width, greaterThan(240));
      expect(cover.height, cover.width);
      final title = tester.getRect(find.text('Current track'));
      final artist = tester.getRect(find.text('Artist'));
      final clock = tester.getRect(find.text('0:03 / 3:00'));
      expect(title.left, cover.left);
      expect(title.top, greaterThanOrEqualTo(cover.bottom));
      expect(artist.top, greaterThan(title.bottom));
      expect(clock.top, greaterThan(artist.bottom));
      expect(
        clock.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(PhosphorSpectrum)).top),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phosphor skin fills a 1920x1080 upper screen without overflow',
    (tester) async {
      await mount(
        tester,
        load: (_) async => _staticLyrics,
        prefs: {'lyricsStyle': '终端'},
        size: const Size(1920, 1080),
      );
      expect(find.byType(PhosphorScreen), findsOneWidget);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
