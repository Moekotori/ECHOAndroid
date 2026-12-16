import 'package:echo_platform/echo_platform.dart';

import '../headphone/correction_response.dart';
import 'settings_controller.dart';
import 'local_audio_capabilities.dart';
import 'portable_equalizer_presets.dart';

/// Stable AutoEq IDs from the catalog bundled with the pinned Android core.
const headphoneDspProfiles = {
  'Sennheiser HD 600': 'autoeq:ee7731c015145e1f08de',
  'Sennheiser HD 650': 'autoeq:0ddd8ec2a2f770c7efae',
  'Sony WH-1000XM5': 'autoeq:e627719de34a5efdacea',
  'Apple AirPods Pro 2': 'autoeq:28b2c5c5d9af866e9bb6',
  'Moondrop Aria': 'autoeq:f98cfbf17650ebd3f70f',
};

/// Applying a catalog result saves its full curve and enables correction.
void applyHeadphonePreset(SettingsController settings, HeadphonePreset preset) {
  settings.setAll(headphonePresetValues(preset));
}

/// The setting values that select [preset] and switch correction on.
Map<String, Object> headphonePresetValues(HeadphonePreset preset) => {
  'headphoneOn': true,
  'headphone': preset.model,
  'headphonePresetId': preset.id,
  'headphonePresetAttribution': '${preset.source.label} · ${preset.author}',
  'headphoneConfiguration': preset.configuration,
};

/// Returns the saved preset even while correction is switched off.
String? selectedHeadphonePresetId(SettingsController settings) {
  final id = settings.text('headphonePresetId');
  if (id.isNotEmpty && settings.text('headphoneConfiguration').isNotEmpty) {
    return id;
  }
  return headphoneDspProfiles[settings.text('headphone')];
}

double headphoneCorrectionStrength(SettingsController s) {
  final value = s.number('headphoneStrength');
  return value.isFinite ? value.clamp(0.0, 100.0) : 100.0;
}

/// An empty string represents a saved curve at 0%, while null leaves legacy
/// model-only presets to the platform's catalog resolver.
String? effectiveHeadphoneConfiguration(SettingsController s) {
  final configuration = s.text('headphoneConfiguration');
  if (s.text('headphonePresetId').isEmpty || configuration.isEmpty) return null;
  final strength = headphoneCorrectionStrength(s);
  if (strength == 100) return configuration;
  final curve = CorrectionCurve.parse(configuration);
  if (curve == null || !curve.supportsStrength) return configuration;
  return strength == 0 ? '' : curve.configurationAtStrength(strength / 100);
}

PlaybackDspOptions playbackDspOptions(
  SettingsController s, {
  String? headphoneFallback,
}) {
  final configuration = effectiveHeadphoneConfiguration(s);
  final headphoneActive =
      s.flag('headphoneOn') &&
      !s.headphoneAuditionBypass &&
      configuration != '';
  return (
    bitPerfect: supportsAndroidAudioControls && s.flag('bitPerfect'),
    portableEqualizer: activePortableEq(s)?['code'] as String?,
    balance: s.number('balance'),
    headphoneProfile: switch (selectedHeadphonePresetId(s)) {
      final id? when headphoneActive => (
        model:
            s.text('headphoneConfiguration').isEmpty &&
                s.text('headphone') == 'Apple AirPods Pro 2'
            ? 'Apple AirPods Pro 2 ANC mode'
            : s.text('headphone'),
        id: id,
      ),
      _ => null,
    },
    headphoneConfiguration: headphoneActive
        ? configuration ?? headphoneFallback
        : null,
    replayGain: switch (s.text('replayGain')) {
      '自动' => PlaybackReplayGain.auto,
      '按曲目' => PlaybackReplayGain.track,
      '按专辑' => PlaybackReplayGain.album,
      _ => PlaybackReplayGain.off,
    },
    limiter: s.flag('dspLimiter'),
    limiterCeilingDb: s.number('dspLimiterCeiling'),
    compressor: switch (s.text('dspCompressor')) {
      'gentle' => PlaybackCompressor.gentle,
      'night' => PlaybackCompressor.night,
      _ => PlaybackCompressor.off,
    },
    stereoEffect: switch (s.text('dspStereo')) {
      'crossfeed' => PlaybackStereoEffect.crossfeed,
      'hrtf' when supportsAndroidAudioControls => PlaybackStereoEffect.hrtf,
      _ => PlaybackStereoEffect.off,
    },
    crossfeedAmount: s.number('dspCrossfeed'),
    hrtfAmount: s.number('dspHrtf'),
    soundPreset:
        supportsAndroidAudioControls &&
            s.flag('soundPresetOn') &&
            !s.soundPresetAuditionBypass
        ? s.soundPreset
        : null,
    mseb: s.flag('msebOn') ? PlaybackMsebValues(msebValues(s)) : null,
    channelRouting: _channelRouting(s),
    loudness: _loudness(s),
  );
}

List<double> msebValues(SettingsController s) => [
  for (final band in PlaybackMsebBand.values) s.number('mseb.${band.name}'),
];

/// 「左右单独」关闭时两侧都按平直处理，保留各自的值以便再打开。
PlaybackChannelCalibration _channelSide(SettingsController s, String side) =>
    !s.flag('channelSidesOn')
    ? _flatChannel
    : (
        gainDb: s.number('channel.$side.gain'),
        invert: s.flag('channel.$side.invert'),
        delayMs: s.number('channel.$side.delay'),
        toneDb: (
          s.number('channel.$side.low'),
          s.number('channel.$side.mid'),
          s.number('channel.$side.high'),
        ),
      );

const _flatChannel = (
  gainDb: 0.0,
  invert: false,
  delayMs: 0.0,
  toneDb: (0.0, 0.0, 0.0),
);

PlaybackChannelRouting? _channelRouting(SettingsController s) {
  final enabled = s.flag('channelRoutingOn');
  final mode =
      PlaybackChannelMode.values.asNameMap()[s.text('channelMode')] ??
      PlaybackChannelMode.off;
  final swap = s.flag('channelSwap');
  final constantPower = s.flag('channelConstantPower');
  final left = _channelSide(s, 'left');
  final right = _channelSide(s, 'right');
  if (enabled &&
      mode == PlaybackChannelMode.off &&
      !swap &&
      constantPower &&
      left == _flatChannel &&
      right == _flatChannel) {
    return null;
  }
  return (
    enabled: enabled,
    mode: mode,
    swap: swap,
    constantPower: constantPower,
    left: left,
    right: right,
  );
}

bool channelRoutingActive(SettingsController s) {
  if (!s.flag('channelRoutingOn')) return false;
  final routing = _channelRouting(s);
  return s.number('balance') != 0 ||
      (routing != null &&
          (routing.mode != PlaybackChannelMode.off ||
              routing.swap ||
              routing.left != _flatChannel ||
              routing.right != _flatChannel));
}

PlaybackLoudness? _loudness(SettingsController s) {
  final volume = s.number('pcmVolume');
  final preamp = s.number('replayGainPreamp');
  final compensation = s.flag('equalLoudnessOn')
      ? (
          referenceDb: s.number('equalLoudnessReference'),
          bassDb: s.number('equalLoudnessBass'),
          trebleDb: s.number('equalLoudnessTreble'),
        )
      : null;
  if (volume == 0 && preamp == 0 && compensation == null) return null;
  return (
    volumeDb: volume,
    replayGainPreampDb: preamp,
    compensation: compensation,
  );
}

bool msebActive(SettingsController s) =>
    s.flag('msebOn') && msebValues(s).any((value) => value.abs() >= .5);

bool loudnessActive(SettingsController s) =>
    s.text('replayGain') != '关' ||
    s.number('pcmVolume') != 0 ||
    s.flag('equalLoudnessOn');

bool hasAdditionalDsp(SettingsController s) {
  final effects = playbackDspOptions(s);
  return effects.headphoneProfile != null ||
      channelRoutingActive(s) ||
      msebActive(s) ||
      loudnessActive(s) ||
      effects.limiter ||
      effects.compressor != PlaybackCompressor.off ||
      effects.soundPreset != null ||
      (effects.stereoEffect == PlaybackStereoEffect.crossfeed &&
          effects.crossfeedAmount > 0) ||
      (effects.stereoEffect == PlaybackStereoEffect.hrtf &&
          effects.hrtfAmount > 0);
}
