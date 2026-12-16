import 'package:echo_platform/echo_platform.dart';

import '../../l10n/localization.dart';
import 'equalizer_presets.dart';
import 'local_audio_capabilities.dart';
import 'replay_gain_action.dart';
import 'settings_catalog.dart';

List<SettingSection> msebSections(
  AppLocalizations l10n,
  SettingNotice notice,
  SettingTest bypassed,
) => [
  SettingSection(
    notice: notice,
    footer: l10n.msebDetail,
    rows: [
      _dspError(l10n),
      ToggleSetting('msebOn', label: l10n.msebEnable, dim: bypassed),
      MsebPresetSetting(label: l10n.preset, dim: bypassed),
    ],
  ),
  for (final bands in [
    PlaybackMsebBand.values.take(4),
    PlaybackMsebBand.values.skip(4).take(4),
    PlaybackMsebBand.values.skip(8),
  ])
    SettingSection(
      rows: [
        for (final band in bands)
          MsebBandSetting(
            band,
            label: _msebBandLabel(l10n, band),
            low: _msebBandEnds(l10n, band).$1,
            high: _msebBandEnds(l10n, band).$2,
            dim: bypassed,
          ),
      ],
    ),
];

String _msebBandLabel(AppLocalizations l10n, PlaybackMsebBand band) =>
    switch (band) {
      PlaybackMsebBand.temperature => l10n.msebTemperature,
      PlaybackMsebBand.bassExtension => l10n.msebBassExtension,
      PlaybackMsebBand.bassTexture => l10n.msebBassTexture,
      PlaybackMsebBand.noteThickness => l10n.msebThickness,
      PlaybackMsebBand.voice => l10n.msebVoicePosition,
      PlaybackMsebBand.femaleOvertones => l10n.msebOvertones,
      PlaybackMsebBand.sibilanceLf => l10n.msebSibilanceLow,
      PlaybackMsebBand.sibilanceHf => l10n.msebSibilanceHigh,
      PlaybackMsebBand.impulseResponse => l10n.msebTransient,
      PlaybackMsebBand.air => l10n.msebAir,
    };

/// 负值端和正值端的听感词，沿用 ECHOAndroid 的叫法。
(String, String) _msebBandEnds(
  AppLocalizations l10n,
  PlaybackMsebBand band,
) => switch (band) {
  PlaybackMsebBand.temperature => (l10n.msebEndCool, l10n.msebEndWarm),
  PlaybackMsebBand.bassExtension => (l10n.msebEndLight, l10n.msebEndDeep),
  PlaybackMsebBand.bassTexture => (l10n.msebEndTight, l10n.msebEndFull),
  PlaybackMsebBand.noteThickness => (l10n.msebEndCrisp, l10n.msebEndThick),
  PlaybackMsebBand.voice => (l10n.msebEndBack, l10n.msebEndForward),
  PlaybackMsebBand.femaleOvertones => (l10n.msebEndSmooth, l10n.msebEndVivid),
  PlaybackMsebBand.sibilanceLf ||
  PlaybackMsebBand.sibilanceHf => (l10n.msebEndSoft, l10n.msebEndCrisp),
  PlaybackMsebBand.impulseResponse => (l10n.msebEndRelaxed, l10n.msebEndFast),
  PlaybackMsebBand.air => (l10n.msebEndSoft, l10n.msebEndOpen),
};

List<SettingSection> channelRoutingSections(
  AppLocalizations l10n,
  SettingNotice notice,
  SettingTest bypassed,
) => [
  SettingSection(
    notice: notice,
    footer: l10n.balanceDetail,
    rows: [
      _dspError(l10n),
      ToggleSetting(
        'channelRoutingOn',
        label: l10n.channelRoutingEnable,
        dim: bypassed,
      ),
      BalanceSetting(label: l10n.balance, dim: bypassed),
      ChoiceSetting(
        'channelMode',
        label: l10n.channelOutputMode,
        options: [
          for (final mode in PlaybackChannelMode.values) (mode.name, null),
        ],
        dim: bypassed,
      ),
      ToggleSetting('channelSwap', label: l10n.channelSwap, dim: bypassed),
      ToggleSetting(
        'channelConstantPower',
        label: l10n.channelConstantPower,
        dim: bypassed,
      ),
    ],
  ),
  for (final (side, title) in [
    ('left', l10n.channelLeft),
    ('right', l10n.channelRight),
  ])
    SettingSection(
      title: title,
      rows: [
        _db('channel.$side.gain', l10n.channelGain, -12, 6, 36, bypassed),
        ToggleSetting(
          'channel.$side.invert',
          label: l10n.channelInvert,
          dim: bypassed,
        ),
        SliderSetting(
          'channel.$side.delay',
          label: l10n.channelDelay,
          min: 0,
          max: 10,
          divisions: 100,
          format: (value) => '${value.toStringAsFixed(1)} ms',
          dim: bypassed,
        ),
        _db('channel.$side.low', l10n.channelToneLow, -6, 3, 18, bypassed),
        _db('channel.$side.mid', l10n.channelToneMid, -6, 3, 18, bypassed),
        _db('channel.$side.high', l10n.channelToneHigh, -6, 3, 18, bypassed),
      ],
    ),
];

List<SettingSection> loudnessSections(
  AppLocalizations l10n,
  SettingNotice notice,
  SettingTest bypassed,
) => [
  SettingSection(
    notice: notice,
    footer: l10n.equalLoudnessDetail,
    rows: [
      _dspError(l10n),
      _db('pcmVolume', l10n.pcmVolume, -60, 0, 120, bypassed),
      ToggleSetting(
        'equalLoudnessOn',
        label: l10n.equalLoudness,
        dim: bypassed,
      ),
      _db(
        'equalLoudnessReference',
        l10n.equalLoudnessReference,
        -30,
        0,
        60,
        bypassed,
      ),
      _db('equalLoudnessBass', l10n.equalLoudnessBass, 0, 12, 24, bypassed),
      _db('equalLoudnessTreble', l10n.equalLoudnessTreble, 0, 6, 12, bypassed),
    ],
  ),
  SettingSection(
    title: l10n.replayGain,
    footer: l10n.replayGainTagDetail,
    rows: [
      SegmentSetting(
        'replayGain',
        options: ['关', '自动', '按曲目', '按专辑'],
        dim: bypassed,
      ),
      _db('replayGainPreamp', l10n.replayGainPreamp, -12, 6, 36, bypassed),
      if (supportsAndroidAudioControls)
        ActionSetting(
          label: l10n.replayGainAnalyze,
          button: l10n.replayGainStart,
          run: analyzeReplayGain,
        ),
    ],
  ),
];

InfoSetting _dspError(AppLocalizations l10n) => InfoSetting(
  label: l10n.dspApplyFailed,
  visible: (settings) => settings.dspFailed,
  value: (_, _) => '',
);

SliderSetting _db(
  String key,
  String label,
  double min,
  double max,
  int divisions,
  SettingTest bypassed,
) => SliderSetting(
  key,
  label: label,
  min: min,
  max: max,
  divisions: divisions,
  format: formatGain,
  dim: bypassed,
);
