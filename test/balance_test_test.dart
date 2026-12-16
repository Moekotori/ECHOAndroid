import 'dart:typed_data' show Endian;

import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/features/balance/balance_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'the test follows the production linear and constant-power balance laws',
    () {
      const center = ChannelTestMode.center;
      expect(channelTestGains(center, 0, constantPower: true), (
        left: 1.0,
        right: 1.0,
      ));
      expect(channelTestGains(center, .5, constantPower: false), (
        left: .5,
        right: 1.0,
      ));
      expect(channelTestGains(center, -.5, constantPower: false), (
        left: 1.0,
        right: .5,
      ));
      final soft = channelTestGains(center, .5, constantPower: true);
      expect(soft.left, closeTo(.5412, .0001));
      expect(soft.right, 1.0);
      expect(channelTestGains(ChannelTestMode.left, .5, constantPower: true), (
        left: 1.0,
        right: 0.0,
      ));
      expect(
        channelTestGains(ChannelTestMode.right, -.5, constantPower: true),
        (left: 0.0, right: 1.0),
      );
    },
  );

  testWidgets('auditions physical channels and only saves after confirmation', (
    tester,
  ) async {
    const channel = MethodChannel('app.echo.platform/channel-test');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final settings = SettingsController();
    final player = PlayerController();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      settings.dispose();
      player.dispose();
    });
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: BalancePage()),
          ),
        ),
      ),
    );
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.tap(find.text(l.channelTest));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.channelLeftOnly));
    await tester.pump();
    expect(calls.last.method, 'play');
    expect(calls.last.arguments['left'], 1);
    expect(calls.last.arguments['right'], 0);
    expect(calls.last.arguments['durationMs'], 2000);
    final pcm = calls.last.arguments['samples'] as Uint8List;
    expect(pcm.length, 48000);
    final data = ByteData.sublistView(pcm);
    final peak = List.generate(
      pcm.length ~/ 2,
      (i) => data.getInt16(i * 2, Endian.little).abs(),
    ).reduce((a, b) => a > b ? a : b);
    expect(peak, inInclusiveRange(1, 2048));
    await tester.pump(const Duration(seconds: 2));
    expect(calls.last.method, 'stop');

    await tester.tap(find.text(l.channelRightOnly));
    await tester.pump();
    expect(calls.last.arguments['left'], 0);
    expect(calls.last.arguments['right'], 1);
    await tester.tap(
      find
          .descendant(
            of: find.byType(SheetFrame),
            matching: find.text(l.centered),
          )
          .first,
    );
    await tester.pump();
    expect(calls.last.arguments['durationMs'], 15000);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(.25);
    await tester.pump(const Duration(milliseconds: 64));
    expect(calls.last.method, 'gain');
    expect(calls.last.arguments['left'], lessThan(1));
    expect(calls.last.arguments['right'], 1);
    expect(settings.number('balance'), 0);
    await tester.tap(find.text(l.channelTestApply));
    await tester.pumpAndSettle();
    expect(settings.number('balance'), .25);
    expect(settings.flag('channelRoutingOn'), isTrue);
    expect(calls.last.method, 'stop');
  });
}
