import 'package:echo_platform/echo_platform.dart';

import '../../l10n/localization.dart';

/// 预设音效按听感分四组，页面按此顺序分段排列。
enum SoundPresetFamily { tone, space, texture, motion }

const soundPresetFamilies = <SoundPresetFamily, List<PlaybackSoundPreset>>{
  SoundPresetFamily.tone: [
    PlaybackSoundPreset.vocal,
    PlaybackSoundPreset.bass,
    PlaybackSoundPreset.warm,
    PlaybackSoundPreset.night,
    PlaybackSoundPreset.deEss,
    PlaybackSoundPreset.transient,
  ],
  SoundPresetFamily.space: [
    PlaybackSoundPreset.wide,
    PlaybackSoundPreset.headphones,
    PlaybackSoundPreset.live,
    PlaybackSoundPreset.hall,
    PlaybackSoundPreset.echo,
  ],
  SoundPresetFamily.texture: [
    PlaybackSoundPreset.tape,
    PlaybackSoundPreset.tube,
    PlaybackSoundPreset.vinyl,
    PlaybackSoundPreset.telephone,
    PlaybackSoundPreset.digital,
  ],
  SoundPresetFamily.motion: [
    PlaybackSoundPreset.autoPan,
    PlaybackSoundPreset.tremolo,
    PlaybackSoundPreset.phaser,
    PlaybackSoundPreset.flanger,
    PlaybackSoundPreset.autoWah,
    PlaybackSoundPreset.ringMod,
  ],
};

SoundPresetFamily soundPresetFamily(PlaybackSoundPreset preset) {
  for (final MapEntry(:key, :value) in soundPresetFamilies.entries) {
    if (value.contains(preset)) return key;
  }
  return SoundPresetFamily.tone;
}

String soundPresetFamilyLabel(AppLocalizations l10n, SoundPresetFamily f) =>
    switch (f) {
      SoundPresetFamily.tone => l10n.soundPresetFamilyTone,
      SoundPresetFamily.space => l10n.soundPresetFamilySpace,
      SoundPresetFamily.texture => l10n.soundPresetFamilyTexture,
      SoundPresetFamily.motion => l10n.soundPresetFamilyMotion,
    };

/// 预设名下方的一句听感说明。
String soundPresetDetail(AppLocalizations l10n, PlaybackSoundPreset preset) =>
    switch (preset) {
      PlaybackSoundPreset.vocal => l10n.soundPresetDetailVocal,
      PlaybackSoundPreset.bass => l10n.soundPresetDetailBass,
      PlaybackSoundPreset.warm => l10n.soundPresetDetailWarm,
      PlaybackSoundPreset.wide => l10n.soundPresetDetailWide,
      PlaybackSoundPreset.live => l10n.soundPresetDetailLive,
      PlaybackSoundPreset.hall => l10n.soundPresetDetailHall,
      PlaybackSoundPreset.tape => l10n.soundPresetDetailTape,
      PlaybackSoundPreset.night => l10n.soundPresetDetailNight,
      PlaybackSoundPreset.headphones => l10n.soundPresetDetailHeadphones,
      PlaybackSoundPreset.echo => l10n.soundPresetDetailEcho,
      PlaybackSoundPreset.tube => l10n.soundPresetDetailTube,
      PlaybackSoundPreset.vinyl => l10n.soundPresetDetailVinyl,
      PlaybackSoundPreset.autoPan => l10n.soundPresetDetailAutoPan,
      PlaybackSoundPreset.deEss => l10n.soundPresetDetailDeEss,
      PlaybackSoundPreset.tremolo => l10n.soundPresetDetailTremolo,
      PlaybackSoundPreset.phaser => l10n.soundPresetDetailPhaser,
      PlaybackSoundPreset.transient => l10n.soundPresetDetailTransient,
      PlaybackSoundPreset.flanger => l10n.soundPresetDetailFlanger,
      PlaybackSoundPreset.telephone => l10n.soundPresetDetailTelephone,
      PlaybackSoundPreset.digital => l10n.soundPresetDetailDigital,
      PlaybackSoundPreset.autoWah => l10n.soundPresetDetailAutoWah,
      PlaybackSoundPreset.ringMod => l10n.soundPresetDetailRingMod,
    };
