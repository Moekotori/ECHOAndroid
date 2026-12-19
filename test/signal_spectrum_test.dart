import 'dart:typed_data';

import 'package:echo_mobile/features/player/signal_spectrum.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('opens a native spectrum and releases it on direct output', (
    tester,
  ) async {
    const channel = MethodChannel('app.echo.platform/playback/dsp-spectrum');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final settings = SettingsController();
    addTearDown(settings.dispose);

    Future<void> show({required bool direct}) => tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: SignalSpectrum(
                  playing: true,
                  direct: direct,
                  preview: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await show(direct: false);
    expect(calls, isEmpty);
    await tester.tap(find.text(l10n.signalSpectrum));
    await tester.pump();
    expect(calls, ['listen']);
    expect(find.text(l10n.signalSpectrumWaiting), findsOneWidget);

    // 锁屏时可能没有下一帧，不能等淡出结束才停止原生采集。
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    await tester.idle();
    final background = List.of(calls);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(background, ['listen', 'cancel']);
    expect(calls, ['listen', 'cancel', 'listen']);
    calls.clear();

    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'maxHz': 20000,
        'before': Float64List.fromList([-60, -28, -50]),
        'after': Float64List.fromList([-60, -22, -50]),
        'clippedSamples': 3,
        'outputPeakDbfs': 2.1,
        'outputLeftPeakDbfs': -6.0,
        'outputRightPeakDbfs': -18.0,
      }),
      (_) {},
    );
    await tester.pump();
    // 等待中换成实时频谱有一段淡入和高度过渡。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.signalSpectrumBeforeEq), findsOneWidget);
    expect(find.text(l10n.signalSpectrumAfterEq), findsOneWidget);
    expect(find.text(l10n.signalLeftChannel), findsOneWidget);
    expect(find.text(l10n.signalRightChannel), findsOneWidget);
    expect(find.text('-6.0 dBFS'), findsOneWidget);
    expect(find.text('-18.0 dBFS'), findsOneWidget);
    expect(find.text(l10n.signalSpectrumClips(3)), findsOneWidget);
    expect(find.text(l10n.signalClipPeak('2.1')), findsOneWidget);
    expect(settings.number('pcmVolume'), 0);
    await tester.tap(find.text(l10n.signalClipApply('-3.5')));
    await tester.pump();
    expect(settings.number('pcmVolume'), -3.5);
    expect(find.text(l10n.signalClipPeak('2.1')), findsNothing);

    await show(direct: true);
    // 在淡出动画结束前就释放原生采集。
    expect(calls, ['cancel']);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.signalSpectrumDirect), findsOneWidget);
    expect(find.text(l10n.signalSpectrumClips(3)), findsNothing);
  });
}
