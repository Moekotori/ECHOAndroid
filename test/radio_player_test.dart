import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/broadcast/recommended_stations.dart';
import 'package:echo_mobile/features/broadcast/station_artwork.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/sleep_timer_sheet.dart';
import 'package:echo_mobile/features/radio_player/live_radio_deck.dart';
import 'package:echo_mobile/features/radio_player/radio_deck.dart';
import 'package:echo_mobile/features/radio_player/radio_decor.dart';
import 'package:echo_mobile/features/radio_player/radio_player.dart';
import 'package:echo_mobile/features/radio_player/tuner_dial.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_radio_deck.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('splits an FM frequency off the station name', () {
    expect(splitFrequency('广州交通广播 FM106.1'), (
      name: '广州交通广播',
      frequency: '106.1',
    ));
    expect(splitFrequency('Radio One (FM 99.3 MHz)'), (
      name: 'Radio One',
      frequency: '99.3',
    ));
    expect(splitFrequency('广东音乐之声调频99.3'), (name: '广东音乐之声', frequency: '99.3'));
    // 波段外的数字和没有频率的网络台保持原样。
    expect(splitFrequency('Club FM 120.5'), (
      name: 'Club FM 120.5',
      frequency: null,
    ));
    expect(splitFrequency('Lofi Hours'), (name: 'Lofi Hours', frequency: null));
  });

  Future<SampleRadioDeck> pumpRadio(
    WidgetTester tester, {
    int current = 2,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final deck = SampleRadioDeck(
      current: current,
      tuneDelay: const Duration(milliseconds: 300),
    );
    addTearDown(deck.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        theme: echoTheme(Brightness.dark),
        home: RadioPlayer(
          deck: deck,
          onClose: () {},
          onCast: () {},
          onSleep: () {},
          onMore: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    return deck;
  }

  testWidgets('shows the station, its frequency and what is on air', (
    tester,
  ) async {
    await pumpRadio(tester);
    expect(find.text('广州汽车音乐电台'), findsOneWidget);
    expect(find.text('102.7'), findsWidgets);
    expect(find.text('午后音乐厅'), findsOneWidget);
    expect(find.text('之前 · 粤语金曲时间'), findsOneWidget);
    expect(find.text('直播'), findsOneWidget);
  });

  testWidgets('next station tunes, then goes live', (tester) async {
    final deck = await pumpRadio(tester);
    await tester.tap(find.bySemanticsLabel('下一台'));
    await tester.pump();
    expect(deck.current, 3);
    expect(deck.status, RadioStatus.tuning);
    expect(find.text('正在连接电台'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 500));
    expect(deck.status, RadioStatus.live);
    expect(find.text('广东珠江经济台'), findsOneWidget);
  });

  testWidgets('a stream without a frequency shows its name large', (
    tester,
  ) async {
    await pumpRadio(tester, current: 6);
    expect(find.text('Lofi Hours'), findsOneWidget);
    expect(find.text('CH 07 · STREAM'), findsOneWidget);
    expect(find.byType(RadioBandScale), findsNothing);
    expect(find.text('Kisuke — Slow Tide'), findsOneWidget);
    // 最后一台没有下一台。
    await tester.tap(find.bySemanticsLabel('下一台'));
    await tester.pump();
    expect(find.text('Lofi Hours'), findsOneWidget);
  });

  testWidgets('short and landscape radio layouts keep controls reachable', (
    tester,
  ) async {
    await pumpRadio(tester);
    final more = find.bySemanticsLabel('播放设置');
    tester.view.physicalSize = const Size(320, 480);
    await tester.pump();
    await tester.ensureVisible(more);
    expect(more.hitTestable(), findsOneWidget);

    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    expect(
      tester.getCenter(find.byType(RadioBandScale)).dx,
      lessThan(tester.getCenter(find.text('午后音乐厅')).dx),
    );
    final next = find.bySemanticsLabel('下一台');
    await tester.ensureVisible(next);
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the radio sleep timer shows and applies timed choices', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = PlayerController()
      ..enqueue(stationTrack(guangzhouStations[2]), next: true);
    final options = PlayerOptions(player: player, targets: [CastTarget.local]);
    final deck = LiveRadioDeck(
      player: player,
      options: options,
      library: null,
      onFailed: () => fail('Unexpected radio failure'),
    );
    addTearDown(player.dispose);
    addTearDown(options.dispose);
    addTearDown(deck.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        theme: echoTheme(Brightness.light),
        home: Builder(
          builder: (context) => RadioPlayer(
            deck: deck,
            onClose: () {},
            onCast: () {},
            onSleep: () =>
                pickSleepTimer(context, options, includeTrackEnd: false),
            onMore: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(RadioPlayer), findsOneWidget);
    expect(find.text('lhttp.qtfm.cn'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('睡眠定时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('本曲完'), findsNothing);
    await tester.tap(find.text('30 分'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.bySemanticsLabel('睡眠定时 · 30 分'), findsOneWidget);
    expect(options.sleep, 30);
    options.sleep = 0;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reason in ['系统取消', '第二指', '外部换台']) {
    testWidgets('我的电台调谐时$reason，松手不换台，下一次拖动可用', (tester) async {
      final deck = await pumpRadio(tester);
      await tester.tap(find.bySemanticsLabel('我的电台'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final dial = find.byType(TunerDial);
      Future<TestGesture> turn() async {
        final finger = await tester.startGesture(tester.getCenter(dial));
        await finger.moveBy(const Offset(-28, 0));
        await finger.moveBy(const Offset(-104, 0));
        await tester.pump();
        return finger;
      }

      final finger = await turn();
      if (reason == '系统取消') {
        await finger.cancel();
      } else {
        if (reason == '第二指') {
          final other = await tester.startGesture(
            tester.getCenter(find.text('7 个电台')),
          );
          await other.up();
        } else {
          await deck.tune(0);
          await tester.pump();
        }
        await finger.up();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      final current = reason == '外部换台' ? 0 : 2;
      expect(deck.current, current);
      expect(dial, findsOneWidget);
      expect(tester.widget<TunerDial>(dial).index, current);
      await (await turn()).up();
      await tester.pump(const Duration(milliseconds: 600));
      expect(deck.current, current + 1);
    });
  }

  testWidgets('favorite toggles and the station list switches stations', (
    tester,
  ) async {
    final deck = await pumpRadio(tester);
    expect(deck.channels[2].favorite, isTrue);
    await tester.tap(find.bySemanticsLabel('取消收藏'));
    await tester.pump();
    expect(deck.channels[2].favorite, isFalse);

    await tester.tap(find.bySemanticsLabel('我的电台'));
    // 抽屉滑入：页面上有常驻动画，不能等到完全静止，分几次推进。
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('7 个电台'), findsOneWidget);
    await tester.tap(find.text('广州交通广播').last);
    await tester.pump(const Duration(milliseconds: 600));
    expect(deck.current, 1);
    await tester.pump(const Duration(milliseconds: 500));
  });
}
