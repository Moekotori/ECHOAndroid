import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../library/track.dart' show dsdFamilyLabel;
import '../player/player_controller.dart';
import 'settings_controller.dart';
import 'equalizer_presets.dart' show formatGain;
import '../../l10n/localization.dart';

String sampleRateKhz(int hz) =>
    (hz / 1000).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

String formatSampleRate(int hz) => '${sampleRateKhz(hz)} kHz';

/// 「正在输出」显示的内容。原生播放时读播放服务的真实状态，样例模式按设置项推算。
@immutable
class OutputInfo {
  const OutputInfo({
    required this.device,
    required this.mode,
    required this.format,
    required this.usb,
    required this.exclusive,
    required this.needsPermission,
    this.dsdMode,
    this.sampleRateHz,
    this.bitDepth,
    this.dsdRateHz,
    this.pcmUpsampling,
    this.dspState,
    this.dspSampleRateHz,
    this.dspReplayGainDb,
  });

  final String device, mode, format;
  final bool usb, exclusive, needsPermission;
  final LocalDsdMode? dsdMode;
  final LocalPcmDspState? dspState;
  final int? dspSampleRateHz;
  final double? dspReplayGainDb;
  final LocalPcmUpsamplingReadout? pcmUpsampling;

  bool get upsampled => usb && (pcmUpsampling?.factor ?? 1) > 1;
  bool get direct => usb && (mode == 'Bit-Perfect' || dsdMode != null);

  /// 输出端上报的实际格式；没有上报（例如系统混音）时为空。
  final int? sampleRateHz, bitDepth, dsdRateHz;

  static OutputInfo of(BuildContext context) {
    final player = PlayerScope.of(context);
    final s = SettingsScope.of(context);
    if (!player.isNative) {
      final on = s.flag('usbExclusive');
      final track = player.track;
      final spec = track?.quality.spec.split('/') ?? const [];
      final bits = (spec.length == 2 ? int.tryParse(spec.first) : null) ?? 16;
      final rate =
          track?.sampleRateHz ??
          (spec.length == 2
              ? ((double.tryParse(spec.last) ?? 44.1) * 1000).round()
              : 44100);
      final mode = s.pcmUpsampling;
      final applies =
          on &&
          !s.flag('bitPerfect') &&
          mode != LocalPcmUpsamplingMode.off &&
          track != null &&
          player.playing;
      final factor = switch (mode) {
        _ when !applies => 1,
        _ when rate * mode.factor <= 384000 => mode.factor,
        _ when rate * 2 <= 384000 => 2,
        _ => 1,
      };
      final outputRate = rate * factor;
      final outputBits = factor > 1 && bits < 24 ? 24 : bits;
      final rateLabel = formatSampleRate(outputRate);
      return OutputInfo(
        device: on ? 'USB DAC' : context.l10n.phoneSpeaker,
        mode: on
            ? (s.flag('bitPerfect')
                  ? 'Bit-Perfect'
                  : context.l10n.exclusiveShort)
            : context.l10n.systemMixing,
        format: on ? '$outputBits bit / $rateLabel' : '48 kHz',
        usb: on,
        exclusive: on,
        needsPermission: false,
        sampleRateHz: on ? outputRate : null,
        bitDepth: on ? outputBits : null,
        pcmUpsampling: applies
            ? (
                mode: mode,
                sourceRateHz: rate,
                outputRateHz: outputRate,
                factor: factor,
                voicing: factor > 1 ? s.pcmVoicing : LocalPcmVoicing.reference,
                reconstruction: factor > 1
                    ? s.pcmReconstruction
                    : LocalPcmReconstruction.kaiser,
                fallback: factor == mode.factor
                    ? null
                    : LocalPcmUpsamplingFallback.rateLimit,
              )
            : null,
      );
    }
    final state = player.nativeState;
    final out = player.audioOutput;
    final usb = out != LocalAudioOutput.system;
    final rate = state.sampleRateHz;
    final bits = state.bitDepth;
    final dsdMode = state.dsdMode;
    final dsdRate = state.dsdRateHz;
    final pcmFormat = [
      if (bits != null) '$bits bit',
      if (rate != null) formatSampleRate(rate),
    ].join(' / ');
    final format = dsdRate == null
        ? pcmFormat
        : '${dsdFamilyLabel(dsdRate)} / ${(dsdRate / 1000000).toStringAsFixed(4)} MHz';
    return OutputInfo(
      device: usb
          ? (state.deviceName ?? 'USB DAC')
          : (state.audioRouteName ?? context.l10n.systemOutputShort),
      mode: switch (out) {
        LocalAudioOutput.system => context.l10n.systemMixing,
        LocalAudioOutput.usbDisconnected => context.l10n.waitingForConnection,
        LocalAudioOutput.usbPermissionRequired => context.l10n.permissionNeeded,
        LocalAudioOutput.usbPermissionPending =>
          context.l10n.requestingPermission,
        LocalAudioOutput.usbReady => context.l10n.exclusiveReady,
        LocalAudioOutput.usbExclusive => context.l10n.exclusiveShort,
        LocalAudioOutput.bitPerfect => switch (dsdMode) {
          LocalDsdMode.native => 'Native DSD',
          LocalDsdMode.dop => 'DoP',
          _ => 'Bit-Perfect',
        },
      },
      format: format.isEmpty ? context.l10n.notPlaying : format,
      dsdMode: dsdMode,
      dspState: state.dspState,
      dspSampleRateHz: state.dspSampleRateHz,
      dspReplayGainDb: state.dspReplayGainDb,
      sampleRateHz: rate,
      bitDepth: bits,
      dsdRateHz: dsdRate,
      pcmUpsampling: state.pcmUpsampling?.mode == s.pcmUpsampling
          ? state.pcmUpsampling
          : null,
      usb: usb,
      exclusive: player.exclusive,
      needsPermission: out == LocalAudioOutput.usbPermissionRequired,
    );
  }
}

String iosDspDetail(AppLocalizations l10n, OutputInfo output) =>
    switch (output.dspState) {
      null => l10n.notPlaying,
      LocalPcmDspState.pending => l10n.iosDspPending,
      LocalPcmDspState.unavailable => l10n.iosDspSourceUnavailable,
      LocalPcmDspState.idle => l10n.iosDspIdle,
      LocalPcmDspState.processing => [
        if (output.dspSampleRateHz case final rate?) formatSampleRate(rate),
        if (output.dspReplayGainDb case final gain?)
          'ReplayGain ${formatGain(gain)}',
      ].join(' · '),
    };
