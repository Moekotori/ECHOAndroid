import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/hub/cast_outputs.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/cast_sheet.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('播放到列出 DLNA / Chromecast，选中后投放本机队列，选本机停止', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const methods = MethodChannel('app.echo.platform/cast');
    const events = EventChannel('app.echo.platform/cast/events');
    const permissions = MethodChannel('app.echo.platform/library');
    final calls = <MethodCall>[];
    final renderer = {'id': 'avr', 'name': '客厅功放', 'kind': 'dlna'};
    MockStreamHandlerEventSink? sink;
    var active = false;
    var hasNetworkAccess = false;
    var selected = renderer;
    void emit() => sink?.success({
      'scanning': false,
      'permissionRequired': !hasNetworkAccess,
      'devices': [
        if (hasNetworkAccess) ...[
          renderer,
          {
            'id': 'tv',
            'name': '卧室电视',
            'kind': 'chromecast',
            'model': 'Google TV',
          },
        ],
      ],
      'active': active
          ? {
              ...selected,
              'index': 1,
              'count': 3,
              'trackId': 'b',
              'title': 'B',
              'playing': false,
              'positionMs': 0,
              'durationMs': 1000,
              'volume': .5,
            }
          : null,
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, s) {
          sink = s;
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'cast') {
        active = true;
        if ((call.arguments as Map)['rendererId'] == 'tv') {
          selected = {'id': 'tv', 'name': '卧室电视', 'kind': 'chromecast'};
        }
      }
      if (call.method == 'stop') active = false;
      emit();
      return null;
    });
    messenger.setMockMethodCallHandler(permissions, (call) async {
      expect(call.method, 'requestLocalNetwork');
      hasNetworkAccess = true;
      return true;
    });
    addTearDown(() {
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(permissions, null);
    });

    final player = PlayerController();
    addTearDown(player.dispose);
    const queue = [
      Track(
        id: 'a',
        title: 'A',
        artist: '',
        album: '',
        duration: Duration(minutes: 3),
        quality: AudioQuality.lossless('FLAC'),
        cover: CoverArt(0),
        indexKey: 'A',
      ),
      Track(
        id: 'now-playing',
        title: 'Now playing',
        artist: '',
        album: '',
        duration: Duration(minutes: 3),
        quality: AudioQuality.lossless('FLAC'),
        cover: CoverArt(0),
        indexKey: 'N',
      ),
    ];
    player.play(queue[1], queue: queue, startIndex: 1);
    player.toggle();
    player.seek(Duration.zero);
    final lan = CastOutputs(LanCast.device!, player: player);
    addTearDown(lan.dispose);
    final options = PlayerOptions(
      player: player,
      targets: const [CastTarget.local],
      lanCast: lan,
    );
    addTearDown(options.dispose);

    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    var canCast = false;
    final lyricTracks = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        builder: (context, child) => PlayerScope(
          player: player,
          child: ToastHost(bottom: 0, child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => showCastSheet(
                    context,
                    options,
                    onOpenLink: () {},
                    canLanCast: canCast,
                  ),
                  child: const Text('open'),
                ),
                ListenableBuilder(
                  listenable: lan,
                  builder: (context, _) => MiniPlayer(
                    cast: lan,
                    onOpen: () => openPlayerPage(
                      context,
                      PlayerPageConfig(
                        options: options,
                        lyrics: (track) async {
                          lyricTracks.add(track.id);
                          return [const LyricLine(Duration.zero, '远端歌曲歌词')];
                        },
                        onOpenLink: () {},
                      ),
                    ),
                    onQueue: null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // 不可投送的来源不发起会话。
    final stopDiscovery = lan.startDiscovery();
    await open();
    expect(calls.map((c) => c.method), contains('scan'));
    expect(find.text('允许访问局域网后才能发现和控制播放设备。'), findsOneWidget);
    await tester.tap(find.text('权限'));
    await tester.pumpAndSettle();
    expect(find.text('客厅功放'), findsOneWidget);
    expect(find.text('Chromecast · Google TV'), findsOneWidget);
    await tester.tap(find.text('客厅功放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('无法投送此音源'), findsOneWidget);
    expect(calls.where((c) => c.method == 'cast'), isEmpty);
    Navigator.of(tester.element(find.text('客厅功放'))).pop();
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(calls.where((c) => c.method == 'stopScan'), isEmpty);
    stopDiscovery();
    await tester.pump();
    expect(calls.last.method, 'stopScan');

    canCast = true;
    await open();
    await tester.tap(find.text('客厅功放'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    final cast = calls.singleWhere((c) => c.method == 'cast');
    expect(cast.arguments, {
      'rendererId': 'avr',
      'trackId': 'now-playing',
      'queueRevision': 0,
    });
    expect(lan.active?.renderer.name, '客厅功放');
    expect(find.text('客厅功放'), findsOneWidget, reason: 'mini player output');
    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump();
    expect(calls.last.method, 'playPause');
    expect(player.playing, isFalse);
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('歌词'));
    await tester.pumpAndSettle();
    expect(lyricTracks, ['b']);
    expect(find.text('远端歌曲歌词'), findsOneWidget);
    Navigator.of(tester.element(find.text('远端歌曲歌词'))).pop();
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(Slider).first));
    await tester.pump();
    expect(calls.last.method, 'seek');
    await tester.tapAt(tester.getCenter(find.byType(Slider).last));
    await tester.pump();
    expect(calls.last.method, 'setVolume');
    await tester.tap(find.byTooltip('下一首'));
    await tester.pump();
    expect(calls.last.method, 'skip');
    await tester.tap(find.text('播放到'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卧室电视'));
    await tester.pumpAndSettle();
    expect(calls.lastWhere((call) => call.method == 'cast').arguments, {
      'rendererId': 'tv',
      'positionMs': 0,
    });
    expect(lan.active?.renderer.id, 'tv');
    await tester.tap(find.byTooltip('收起播放页'));
    await tester.pumpAndSettle();

    // 回到本机：停止远端投放。
    await open();
    await tester.tap(find.text('这台手机'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(calls.map((c) => c.method), contains('stop'));
    expect(lan.active, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
