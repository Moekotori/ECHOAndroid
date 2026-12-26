import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/signal_path.dart';
import 'package:echo_mobile/features/settings/output_info.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/generated/app_localizations.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(const Locale('zh'));

  test(
    'defaults off and persists the stable native upsampling preference',
    () async {
      final store = MemorySettingsStore({'pcmUpsampling': 'unknown'});
      final settings = await SettingsController.load(store);
      addTearDown(settings.dispose);
      expect(settings.pcmUpsampling, LocalPcmUpsamplingMode.off);
      expect(settings.pcmVoicing, LocalPcmVoicing.reference);
      settings.set('pcmVoicing', LocalPcmVoicing.clear.name);
      expect(settings.pcmReconstruction, LocalPcmReconstruction.kaiser);
      settings.set('pcmReconstruction', LocalPcmReconstruction.echoFir.name);
      settings.set('pcmUpsampling', LocalPcmUpsamplingMode.quadrupleRate.name);
      await settings.flush();
      final restored = await SettingsController.load(store);
      addTearDown(restored.dispose);

      const channel = MethodChannel('app.echo.platform/playback');
      MethodCall? request;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        request = call;
        return null;
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await LocalPlayback.device!.setPcmUpsampling(
        restored.pcmUpsampling,
        voicing: restored.pcmVoicing,
        reconstruction: restored.pcmReconstruction,
      );
      expect(request?.method, 'setPcmUpsampling');
      expect(request?.arguments, {
        'mode': 'quadrupleRate',
        'voicing': 'clear',
        'reconstruction': 'echoFir',
      });
    },
  );

  test('only shows an upsampling readout for a matching active USB stream', () {
    final event = _usbEvent();
    final snapshot = LocalPlaybackSnapshot.fromMap(event);
    expect(snapshot.pcmUpsampling?.factor, 2);
    expect(snapshot.pcmUpsampling?.voicing, LocalPcmVoicing.warm);
    expect(
      snapshot.pcmUpsampling?.reconstruction,
      LocalPcmReconstruction.echoFir,
    );
    expect(
      snapshot.pcmUpsampling?.fallback,
      LocalPcmUpsamplingFallback.unsupportedRate,
    );
    for (final overrides in <Map<String, Object>>[
      {'sampleRateHz': 44100},
      {'output': 'usbReady'},
      {'output': 'bitPerfect'},
      {'playing': false},
      {'speedLocked': true},
    ]) {
      expect(
        LocalPlaybackSnapshot.fromMap({...event, ...overrides}).pcmUpsampling,
        isNull,
      );
    }
  });

  test('signal path shows the effective ratio and why it fell back', () {
    final active = LocalPlaybackSnapshot.fromMap(_usbEvent()).pcmUpsampling!;
    SignalPath pathFor(LocalPcmUpsamplingReadout readout) => buildSignalPath(
      SignalInputs(
        quality: const AudioQuality.hiRes('16/44.1'),
        sampleRateHz: 44100,
        output: OutputInfo(
          device: 'DAC',
          mode: 'USB',
          format: '24 bit / ${sampleRateKhz(readout.outputRateHz)} kHz',
          usb: true,
          exclusive: true,
          needsPermission: false,
          sampleRateHz: readout.outputRateHz,
          bitDepth: 24,
          pcmUpsampling: readout,
        ),
      ),
      l10n,
    );
    final path = pathFor(active);
    expect(path.verdict, SignalVerdict.upsampled);
    expect(path.integrity, SignalIntegrity.altered);
    expect(path.output.value, '24/88.2');
    final stage = path.stages.singleWhere(
      (s) => s.kind == SignalStageKind.resample,
    );
    expect(stage.format, '44.1 kHz → 88.2 kHz');
    expect(stage.facts.map((fact) => fact.value), [
      '4×',
      l10n.pcmReconstructionFirReadout('767'),
      l10n.pcmUpsamplingGainValue,
      l10n.pcmVoicingWarm,
      l10n.pcmUpsamplingUnsupportedRate,
    ]);
    final fallback = pathFor((
      mode: active.mode,
      sourceRateHz: 44100,
      outputRateHz: 44100,
      factor: 1,
      voicing: LocalPcmVoicing.reference,
      reconstruction: LocalPcmReconstruction.kaiser,
      fallback: LocalPcmUpsamplingFallback.outputRejected,
    ));
    expect(fallback.verdict, SignalVerdict.exclusive);
    expect(fallback.stages[3].mark, SignalMark.bypassed);
    expect(
      fallback.stages[3].facts.map((fact) => fact.label),
      isNot(contains(l10n.pcmUpsamplingGain)),
    );
  });

  testWidgets('phone settings save a ratio and show Bit-Perfect priority', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final settings = SettingsController();
    addTearDown(settings.dispose);
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await settle();
    await tester.tap(find.bySemanticsLabel('设置'));
    await settle();
    await tester.tap(find.text('音频处理'));
    await settle();
    final upsampling = find.text(l10n.pcmUpsampling);
    await Scrollable.ensureVisible(tester.element(upsampling), alignment: .5);
    await settle();
    await tester.tap(upsampling.hitTestable());
    await settle();
    // 页面标题和第一行同名，点行。
    await tester.tap(find.text(l10n.pcmUpsampling).last);
    await settle();
    await tester.tap(find.text('4×'));
    await settle();
    expect(settings.pcmUpsampling, LocalPcmUpsamplingMode.quadrupleRate);
    expect(find.text(l10n.pcmUpsamplingBitPerfect), findsOneWidget);
    final filter = find.text(l10n.pcmReconstruction);
    await tester.ensureVisible(filter);
    await settle();
    await tester.tap(filter);
    await settle();
    await tester.tap(find.text(l10n.pcmReconstructionEcho));
    await settle();
    expect(settings.pcmReconstruction, LocalPcmReconstruction.echoFir);
    final voicing = find.text(l10n.pcmVoicing);
    await tester.ensureVisible(voicing);
    await settle();
    await tester.tap(voicing);
    await settle();
    await tester.tap(find.text(l10n.pcmVoicingWarm));
    await settle();
    expect(settings.pcmVoicing, LocalPcmVoicing.warm);
    expect(find.text(l10n.pcmVoicingNote), findsOneWidget);
    await tester.tap(find.text(l10n.pcmVoicingClear));
    await settle();
    expect(settings.pcmVoicing, LocalPcmVoicing.clear);
    expect(find.text(l10n.pcmVoicingNote), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Map<String, Object> _usbEvent() => {
  'output': 'usbExclusive',
  'exclusive': true,
  'playing': true,
  'buffering': false,
  'positionMs': 0,
  'durationMs': 5000,
  'speed': 1,
  'hasNext': false,
  'hasPrevious': false,
  'sampleRateHz': 88200,
  'pcmUpsampling': {
    'mode': 'quadrupleRate',
    'sourceRateHz': 44100,
    'outputRateHz': 88200,
    'factor': 2,
    'voicing': 'warm',
    'reconstruction': 'echoFir',
    'fallback': 'unsupportedRate',
  },
};
