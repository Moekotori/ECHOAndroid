import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../library/track.dart';
import '../settings/equalizer_presets.dart';
import '../settings/output_info.dart';
import '../settings/pcm_upsampling.dart';
import '../settings/playback_dsp_settings.dart';
import '../settings/settings_controller.dart';
import '../settings/sound_preset_labels.dart';
import '../../l10n/localization.dart';
import 'player_options.dart' show CastTarget;

/// 信号链的一句话结论，决定播放页小标签和信号路径抽屉顶部的文字。
enum SignalVerdict {
  streaming,
  nativeDsd,
  dop,
  bitPerfect,
  upsampled,
  processed,
  exclusive,
  mixing;

  /// 原始数据完整到达输出端。
  bool get pure => this == nativeDsd || this == dop || this == bitPerfect;

  String label(AppLocalizations l10n) => switch (this) {
    streaming => l10n.streaming,
    nativeDsd => 'Native DSD',
    dop => 'DoP',
    bitPerfect => 'Bit-Perfect',
    upsampled => l10n.pcmUpsampledOutput,
    processed => l10n.processed,
    exclusive => l10n.exclusiveShort,
    mixing => l10n.systemMixing,
  };
}

/// 曲目来自哪里。只影响「来源」一栏的说明。
enum SignalOrigin { localFile, pcLibrary, mediaServer, plugin, radio, podcast }

/// 环节对采样做了什么：原样通过、改写了采样，或被旁路。
enum SignalMark { pass, changes, bypassed }

/// 经过某个环节之后，数据是否仍与文件一致。连线按它分段着色。
enum SignalIntegrity { intact, altered, unknown }

enum SignalStageKind { source, decode, process, resample, link, output }

@immutable
class SignalFact {
  const SignalFact(this.label, this.value, {this.icon, this.muted = false});
  final String label, value;
  final IconData? icon;

  /// 已设置但当前不生效，或者播放端没有上报。
  final bool muted;
}

@immutable
class SignalStage {
  const SignalStage({
    required this.kind,
    required this.icon,
    required this.title,
    required this.value,
    required this.format,
    required this.integrity,
    this.mark = SignalMark.pass,
    this.facts = const [],
  });
  final SignalStageKind kind;
  final IconData icon;
  final String title, value, format;
  final SignalMark mark;
  final SignalIntegrity integrity;
  final List<SignalFact> facts;
}

/// 一项会改写采样的设置，例如均衡器或变速。
@immutable
class SignalEffect {
  const SignalEffect(this.label, this.value, {this.icon = Icons.tune_rounded});
  final String label, value;
  final IconData icon;
}

/// 链路一端的格式读数：标签、紧凑格式（`24/96`）和一行说明。
@immutable
class SignalEnd {
  const SignalEnd(this.label, this.value, this.detail);
  final String label, value, detail;
}

/// 生成信号路径需要的全部输入。由抽屉从播放器和设置收集，测试里直接构造。
@immutable
class SignalInputs {
  const SignalInputs({
    required this.quality,
    required this.output,
    this.sampleRateHz,
    this.decoderName,
    this.origin = SignalOrigin.localFile,
    this.effects = const [],
    this.effectsBypassed = false,
    this.effectsFailed = false,
    this.casting,
  });

  final AudioQuality quality;
  final int? sampleRateHz;
  final String? decoderName;
  final SignalOrigin origin;
  final OutputInfo output;
  final List<SignalEffect> effects;

  /// Bit-Perfect 或 DSD 直通时音效整体旁路。
  final bool effectsBypassed;

  /// 音效设置没能同步到播放服务。
  final bool effectsFailed;
  final CastTarget? casting;

  bool get effectsActive =>
      effects.isNotEmpty && !effectsBypassed && !effectsFailed;

  bool get dsdToPcm =>
      quality.tier == QualityTier.dsd &&
      (output.dsdMode == null || !output.usb);
}

@immutable
class SignalPath {
  const SignalPath({
    required this.verdict,
    required this.stages,
    required this.source,
    required this.output,
    required this.integrity,
  });
  final SignalVerdict verdict;
  final List<SignalStage> stages;

  /// 首尾两端的格式，抽屉顶部并排对照。
  final SignalEnd source, output;

  /// 到达输出端时数据是否与文件一致。
  final SignalIntegrity integrity;
}

/// 曲目自身的格式，例如 `FLAC 24/96`、`DSD64`。标签里没有时返回空。
String? trackFormat(AudioQuality q) => switch (q.tier) {
  QualityTier.hiRes => '${q.codec} ${q.spec}',
  QualityTier.dsd => q.spec,
  QualityTier.lossy => q.badge,
  QualityTier.lossless => q.codec.isEmpty ? null : q.codec,
};

/// 只看输出和投送目标的结论，供播放页小标签这种不需要逐级细节的地方用。
SignalVerdict signalVerdict(SignalInputs i) {
  final o = i.output;
  if (i.casting != null) return SignalVerdict.streaming;
  if (o.usb && o.dsdMode == LocalDsdMode.native) return SignalVerdict.nativeDsd;
  if (o.usb && o.dsdMode == LocalDsdMode.dop) return SignalVerdict.dop;
  if (o.direct) return SignalVerdict.bitPerfect;
  if (o.upsampled) return SignalVerdict.upsampled;
  if (i.effectsActive) return SignalVerdict.processed;
  if (o.usb) return SignalVerdict.exclusive;
  return SignalVerdict.mixing;
}

/// 按「来源 → 解码 → 音效处理 → 输出」排出各个环节。投送时换成「来源 → Echo Link → 对方设备」。
/// 只陈述已知的事实：输出格式取播放端上报的值，系统混音时不按曲目推测。
SignalPath buildSignalPath(SignalInputs i, AppLocalizations l10n) {
  final verdict = signalVerdict(i);
  final source = _sourceStage(i, l10n);
  final sourceEnd = _sourceEnd(i, l10n);
  if (i.casting case final t?) {
    return SignalPath(
      verdict: verdict,
      source: sourceEnd,
      output: SignalEnd(
        l10n.signalOutputStage,
        '—',
        t.output.isEmpty ? t.name : '${t.name} · ${t.output}',
      ),
      integrity: SignalIntegrity.intact,
      stages: [
        source,
        SignalStage(
          kind: SignalStageKind.link,
          icon: Icons.wifi_tethering_rounded,
          title: l10n.linkStreaming,
          value: l10n.directTransferDetail,
          format: l10n.noTranscoding,
          integrity: SignalIntegrity.intact,
        ),
        SignalStage(
          kind: SignalStageKind.output,
          icon: t.icon,
          title: t.name,
          value: t.output.isEmpty ? t.detail : t.output,
          format: '—',
          integrity: SignalIntegrity.unknown,
          facts: [
            SignalFact(l10n.signalDevice, t.name),
            if (t.detail.isNotEmpty) SignalFact(l10n.signalMode, t.detail),
          ],
        ),
      ],
    );
  }
  final decode = _decodeStage(i, l10n);
  final process = _processStage(i, l10n, decode.integrity);
  final resample = _resampleStage(i, l10n, process.integrity);
  final afterProcessing = resample?.integrity ?? process.integrity;
  final output = _outputStage(i, l10n, afterProcessing);
  final integrity = verdict.pure
      ? SignalIntegrity.intact
      // 已知被改写就算改写，哪怕后面还经过了系统混音。
      : afterProcessing == SignalIntegrity.altered
      ? SignalIntegrity.altered
      : SignalIntegrity.unknown;
  return SignalPath(
    verdict: verdict,
    source: sourceEnd,
    output: _outputEnd(i.output, l10n),
    integrity: integrity,
    stages: [source, decode, process, ?resample, output],
  );
}

String _originLabel(SignalOrigin origin, AppLocalizations l10n) =>
    switch (origin) {
      SignalOrigin.localFile => l10n.localFile,
      SignalOrigin.pcLibrary => l10n.signalPcLibrary,
      SignalOrigin.mediaServer => l10n.signalMediaServer,
      SignalOrigin.plugin => l10n.pluginSources,
      SignalOrigin.radio => l10n.internetRadio,
      SignalOrigin.podcast => l10n.podcasts,
    };

SignalEnd _sourceEnd(SignalInputs i, AppLocalizations l10n) {
  final q = i.quality;
  final rate = i.sampleRateHz;
  final value = switch (q.tier) {
    QualityTier.hiRes || QualityTier.dsd => q.spec,
    _ when rate != null && rate > 0 => formatSampleRate(rate),
    QualityTier.lossy => q.spec,
    QualityTier.lossless => q.codec.isEmpty ? '—' : q.codec,
  };
  final detail = [
    if (q.codec.isNotEmpty && q.codec != value) q.codec,
    _originLabel(i.origin, l10n),
  ].join(' · ');
  return SignalEnd(l10n.source, value, detail);
}

SignalEnd _outputEnd(OutputInfo o, AppLocalizations l10n) {
  final value = switch (o) {
    _ when !o.usb => '—',
    OutputInfo(dsdRateHz: final dsd?) => dsdFamilyLabel(dsd),
    OutputInfo(bitDepth: final b?, sampleRateHz: final r?) =>
      '$b/${sampleRateKhz(r)}',
    OutputInfo(sampleRateHz: final r?) => formatSampleRate(r),
    _ => '—',
  };
  return SignalEnd(l10n.signalOutputStage, value, o.device);
}

SignalStage _sourceStage(SignalInputs i, AppLocalizations l10n) {
  final q = i.quality;
  final origin = _originLabel(i.origin, l10n);
  return SignalStage(
    kind: SignalStageKind.source,
    icon: Icons.audio_file_outlined,
    title: l10n.source,
    value: origin,
    format: trackFormat(q) ?? '—',
    integrity: SignalIntegrity.intact,
    facts: [
      SignalFact(l10n.signalOrigin, origin),
      if (q.codec.isNotEmpty) SignalFact(l10n.signalCodec, q.codec),
      if (q.spec.isNotEmpty) SignalFact(l10n.signalSpec, q.spec),
      SignalFact(l10n.signalSampleRate, switch (i.sampleRateHz) {
        final hz? when hz > 0 => formatSampleRate(hz),
        _ => l10n.signalUnreported,
      }, muted: (i.sampleRateHz ?? 0) <= 0),
    ],
  );
}

SignalStage _decodeStage(SignalInputs i, AppLocalizations l10n) {
  final o = i.output;
  final decoder = i.decoderName ?? l10n.signalUnreported;
  final pcm = switch (i.quality.tier) {
    QualityTier.hiRes => 'PCM ${i.quality.spec}',
    _ => 'PCM',
  };
  final (title, value, format) = switch (o.dsdMode) {
    _ when i.dsdToPcm => (l10n.decoding, l10n.signalDsdToPcm, 'PCM'),
    LocalDsdMode.native => (l10n.unpackDsd, l10n.rawDsd, 'DSD'),
    LocalDsdMode.dop => (l10n.packDop, l10n.dopBitstream, 'DoP'),
    _ => (l10n.decoding, decoder, pcm),
  };
  return SignalStage(
    kind: SignalStageKind.decode,
    icon: Icons.memory_rounded,
    title: title,
    value: value,
    format: format,
    // DSD 转 PCM 本身就改写了数据。
    mark: i.dsdToPcm ? SignalMark.changes : SignalMark.pass,
    integrity: i.dsdToPcm ? SignalIntegrity.altered : SignalIntegrity.intact,
    facts: [
      SignalFact(l10n.signalDecoder, o.dsdMode == null ? decoder : value),
      SignalFact(l10n.signalSpec, format),
    ],
  );
}

SignalStage _processStage(
  SignalInputs i,
  AppLocalizations l10n,
  SignalIntegrity before,
) {
  final value = switch (i) {
    _ when i.effects.isEmpty => l10n.signalUntouched,
    _ when i.effectsBypassed => l10n.bitPerfectBypassed,
    _ when i.effectsFailed => l10n.inactive,
    _ when i.effects.length <= 2 => i.effects.map((e) => e.label).join(' · '),
    _ => l10n.activeEffectsCount(i.effects.length),
  };
  return SignalStage(
    kind: SignalStageKind.process,
    icon: Icons.tune_rounded,
    title: l10n.signalProcessing,
    value: value,
    format: i.effectsActive ? '32 bit float' : '—',
    mark: i.effectsActive
        ? SignalMark.changes
        : i.effects.isEmpty
        ? SignalMark.pass
        : SignalMark.bypassed,
    integrity: i.effectsActive ? SignalIntegrity.altered : before,
    facts: [
      for (final e in i.effects)
        SignalFact(e.label, e.value, icon: e.icon, muted: !i.effectsActive),
    ],
  );
}

SignalStage? _resampleStage(
  SignalInputs i,
  AppLocalizations l10n,
  SignalIntegrity before,
) {
  final data = i.output.pcmUpsampling;
  if (data == null || i.output.direct) return null;
  final changed = data.sourceRateHz != data.outputRateHz;
  return SignalStage(
    kind: SignalStageKind.resample,
    icon: Icons.waves_rounded,
    title: l10n.pcmUpsampling,
    value: data.factor > 1
        ? 'ECHO SRC · ${data.factor}×'
        : l10n.pcmUpsamplingOriginal,
    format:
        '${formatSampleRate(data.sourceRateHz)} → ${formatSampleRate(data.outputRateHz)}',
    mark: changed ? SignalMark.changes : SignalMark.bypassed,
    integrity: changed ? SignalIntegrity.altered : before,
    facts: [
      SignalFact(l10n.pcmUpsamplingRequested, '${data.mode.factor}×'),
      if (data.factor > 1) ...[
        SignalFact(
          l10n.pcmUpsamplingFilter,
          pcmReconstructionReadout(l10n, data),
        ),
        SignalFact(l10n.pcmUpsamplingGain, l10n.pcmUpsamplingGainValue),
        SignalFact(l10n.pcmVoicing, pcmVoicingLabel(l10n, data.voicing)),
      ],
      if (data.fallback case final reason?)
        SignalFact(
          l10n.pcmUpsamplingFallback,
          pcmUpsamplingFallbackLabel(l10n, reason),
        ),
    ],
  );
}

SignalStage _outputStage(
  SignalInputs i,
  AppLocalizations l10n,
  SignalIntegrity before,
) {
  final o = i.output;
  final reported = o.usb && o.format != l10n.notPlaying;
  return SignalStage(
    kind: SignalStageKind.output,
    icon: o.usb ? Icons.usb_rounded : Icons.speaker_rounded,
    title: o.device,
    value: o.mode,
    format: o.usb ? o.format : l10n.signalSetBySystem,
    // 系统混音器会按设备采样率重采样，到这里就无法确认了。
    integrity: o.usb ? before : SignalIntegrity.unknown,
    facts: [
      SignalFact(l10n.signalDevice, o.device),
      SignalFact(l10n.signalMode, o.mode),
      SignalFact(
        l10n.signalSpec,
        reported ? o.format : l10n.signalUnreported,
        muted: !reported,
      ),
    ],
  );
}

/// 当前设置里会改写采样的效果，按信号经过的大致顺序排列。
List<SignalEffect> signalEffects(
  SettingsController s,
  AppLocalizations l10n, {
  double speed = 1,
  bool pcmEffectsApplied = true,
}) {
  final dsp = playbackDspOptions(s);
  String percent(double v) => '${(v * 100).round()}%';
  String db(double v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB';
  return [
    if (speed != 1)
      SignalEffect(
        l10n.signalSpeed,
        '${speed.toStringAsFixed(2)}×',
        icon: Icons.speed_rounded,
      ),
    if (pcmEffectsApplied) ...[
      if (dsp.headphoneProfile case final p?)
        SignalEffect(
          l10n.headphoneCorrection,
          p.model,
          icon: Icons.headphones_rounded,
        ),
      if (s.flag('eqOn'))
        SignalEffect(
          l10n.equalizer,
          activeEqualizerLabel(s, l10n),
          icon: Icons.equalizer_rounded,
        ),
      if (msebActive(s))
        SignalEffect('MSEB', l10n.dspEnabled, icon: Icons.graphic_eq_rounded),
      if (dsp.soundPreset case final p?)
        SignalEffect(
          l10n.soundPresets,
          soundPresetLabel(l10n, p),
          icon: Icons.surround_sound_rounded,
        ),
      if (channelRoutingActive(s))
        SignalEffect(
          l10n.channelRouting,
          l10n.dspEnabled,
          icon: Icons.compare_arrows_rounded,
        ),
      if (loudnessActive(s))
        SignalEffect(
          l10n.loudnessSettings,
          l10n.dspEnabled,
          icon: Icons.volume_up_rounded,
        ),
      if (dsp.stereoEffect == PlaybackStereoEffect.crossfeed &&
          dsp.crossfeedAmount > 0)
        SignalEffect(
          l10n.dspCrossfeed,
          percent(dsp.crossfeedAmount),
          icon: Icons.spatial_audio_off_rounded,
        ),
      if (dsp.stereoEffect == PlaybackStereoEffect.hrtf && dsp.hrtfAmount > 0)
        SignalEffect(
          l10n.dspHrtf,
          percent(dsp.hrtfAmount),
          icon: Icons.spatial_audio_off_rounded,
        ),
      if (dsp.compressor != PlaybackCompressor.off)
        SignalEffect(
          l10n.dspCompressor,
          dsp.compressor == PlaybackCompressor.night
              ? l10n.dspNight
              : l10n.dspGentle,
          icon: Icons.compress_rounded,
        ),
      if (dsp.limiter)
        SignalEffect(
          l10n.dspLimiter,
          db(dsp.limiterCeilingDb),
          icon: Icons.vertical_align_top_rounded,
        ),
    ],
  ];
}
