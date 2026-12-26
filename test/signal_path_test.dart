import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/signal_path.dart';
import 'package:echo_mobile/features/player/signal_path_sheet.dart';
import 'package:echo_mobile/features/settings/output_info.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/generated/app_localizations.dart';
import 'package:echo_mobile/l10n/localization.dart'
    show appLocalizationDelegates;
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 信号路径按输出和设置排出环节；输出格式只取上报值，系统混音不推测。
void main() {
  final l10n = lookupAppLocalizations(const Locale('zh'));
  const hiRes = AudioQuality.hiRes('24/96');
  const usb = OutputInfo(
    device: 'USB DAC',
    mode: 'Bit-Perfect',
    format: '24 bit / 96 kHz',
    usb: true,
    exclusive: true,
    needsPermission: false,
    sampleRateHz: 96000,
    bitDepth: 24,
  );
  const speaker = OutputInfo(
    device: '手机扬声器',
    mode: '系统混音',
    format: '未在播放',
    usb: false,
    exclusive: false,
    needsPermission: false,
  );
  const eq = [SignalEffect('均衡器', '人声')];

  testWidgets('signal path identifies ALAC from the selected audio track', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const events = EventChannel('app.echo.platform/playback/state');
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    final settings = SettingsController();
    addTearDown(() {
      player.dispose();
      settings.dispose();
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScope(
          settings: settings,
          child: PlayerScope(
            player: player,
            child: Builder(
              builder: (context) {
                final track = PlayerScope.of(context).track;
                if (track == null) return const SizedBox.shrink();
                final input = signalInputsOf(context, null, track);
                return Text(
                  '${input.quality.codec} ${input.sampleRateHz} '
                  '${input.origin.name} ${input.decoderName}',
                );
              },
            ),
          ),
        ),
      ),
    );

    const state = {
      'trackId': 'opened-audio:sample',
      'title': 'Lipstick On the Glass',
      'playing': false,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 247560,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    };
    sink.success({...state, 'sourceMimeType': 'audio/mp4'});
    await tester.pumpAndSettle();
    expect(find.text(' null localFile null'), findsOneWidget);

    sink.success({
      ...state,
      'sourceMimeType': 'audio/alac',
      'sourceSampleRateHz': 44100,
      'decoderName': 'c2.android.alac.decoder',
    });
    await tester.pumpAndSettle();
    expect(player.nativeState.sourceMimeType, 'audio/alac');
    expect(
      find.text('ALAC 44100 localFile c2.android.alac.decoder'),
      findsOneWidget,
    );

    sink.success({
      ...state,
      'trackId': 'cloud:webdav:aac',
      'sourceMimeType': 'audio/mp4a-latm',
    });
    await tester.pumpAndSettle();
    expect(find.text(' null mediaServer null'), findsOneWidget);
  });

  test('USB Bit-Perfect：音效旁路，输出取上报格式', () {
    final path = buildSignalPath(
      const SignalInputs(
        quality: hiRes,
        sampleRateHz: 96000,
        output: usb,
        effects: eq,
        effectsBypassed: true,
      ),
      l10n,
    );
    expect(path.verdict, SignalVerdict.bitPerfect);
    expect(path.verdict.pure, isTrue);
    expect(path.stages.map((s) => s.kind), [
      SignalStageKind.source,
      SignalStageKind.decode,
      SignalStageKind.process,
      SignalStageKind.output,
    ]);
    final process = path.stages[2];
    expect(process.mark, SignalMark.bypassed);
    expect(process.value, l10n.bitPerfectBypassed);
    expect(process.facts.single.muted, isTrue);
    expect(path.stages.last.format, '24 bit / 96 kHz');
    expect(path.source.value, '24/96');
    expect(path.output.value, '24/96');
    expect(path.integrity, SignalIntegrity.intact);
    expect(
      path.stages.map((s) => s.integrity),
      everyElement(SignalIntegrity.intact),
    );
    expect(path.stages.first.facts.last.value, '96 kHz');
  });

  test('系统混音加均衡器：已处理，输出格式由系统决定', () {
    final path = buildSignalPath(
      const SignalInputs(quality: hiRes, output: speaker, effects: eq),
      l10n,
    );
    expect(path.verdict, SignalVerdict.processed);
    expect(path.stages[2].mark, SignalMark.changes);
    expect(path.stages.last.format, l10n.signalSetBySystem);
    expect(path.stages.last.facts.last.muted, isTrue);
    expect(path.stages.first.facts.last.value, l10n.signalUnreported);
    // 处理之前完整，处理之后改写，系统混音后无法确认。
    expect(path.stages.map((s) => s.integrity), [
      SignalIntegrity.intact,
      SignalIntegrity.intact,
      SignalIntegrity.altered,
      SignalIntegrity.unknown,
    ]);
    expect(path.integrity, SignalIntegrity.altered);
    expect(path.output.value, '—');
  });

  test('没有音效时为未改动；设置未同步时显示未生效', () {
    final clean = buildSignalPath(
      const SignalInputs(quality: hiRes, output: speaker),
      l10n,
    );
    expect(clean.verdict, SignalVerdict.mixing);
    expect(clean.stages[2].value, l10n.signalUntouched);
    expect(clean.stages[2].facts, isEmpty);
    expect(clean.integrity, SignalIntegrity.unknown);

    final failed = buildSignalPath(
      const SignalInputs(
        quality: hiRes,
        output: speaker,
        effects: eq,
        effectsFailed: true,
      ),
      l10n,
    );
    expect(failed.verdict, SignalVerdict.mixing);
    expect(failed.stages[2].value, l10n.inactive);
  });

  test('DSD：原生直出、DoP 与转 PCM', () {
    const dsd = AudioQuality.dsd('DSD64');
    OutputInfo out(LocalDsdMode? mode) => OutputInfo(
      device: 'USB DAC',
      mode: mode == null ? '独占' : 'Native DSD',
      format: 'DSD64 / 2.8224 MHz',
      usb: true,
      exclusive: true,
      needsPermission: false,
      dsdMode: mode,
      dsdRateHz: mode == null ? null : 2822400,
    );
    final native = buildSignalPath(
      SignalInputs(quality: dsd, output: out(LocalDsdMode.native)),
      l10n,
    );
    expect(native.verdict, SignalVerdict.nativeDsd);
    expect(native.stages[1].title, l10n.unpackDsd);
    expect(native.output.value, 'DSD64');

    final dop = buildSignalPath(
      SignalInputs(quality: dsd, output: out(LocalDsdMode.dop)),
      l10n,
    );
    expect(dop.verdict, SignalVerdict.dop);
    expect(dop.stages[1].title, l10n.packDop);

    final pcm = buildSignalPath(
      SignalInputs(quality: dsd, output: out(null)),
      l10n,
    );
    expect(pcm.verdict, SignalVerdict.exclusive);
    expect(pcm.stages[1].value, l10n.signalDsdToPcm);
    expect(pcm.stages[1].mark, SignalMark.changes);
    expect(pcm.integrity, SignalIntegrity.altered);
  });

  test('投送：来源 → Echo Link → 对方设备', () {
    final path = buildSignalPath(
      const SignalInputs(
        quality: hiRes,
        output: speaker,
        casting: CastTarget(
          id: 'pc',
          name: '书房 PC',
          detail: 'Echo Link',
          icon: IconData(0xe30a),
          output: 'WASAPI 独占',
        ),
      ),
      l10n,
    );
    expect(path.verdict, SignalVerdict.streaming);
    expect(path.stages.map((s) => s.kind), [
      SignalStageKind.source,
      SignalStageKind.link,
      SignalStageKind.output,
    ]);
    expect(path.stages.last.value, 'WASAPI 独占');
    expect(path.integrity, SignalIntegrity.intact);
    expect(path.output.detail, '书房 PC · WASAPI 独占');
  });
}
