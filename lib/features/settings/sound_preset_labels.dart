import 'package:echo_platform/echo_platform.dart';

import '../../l10n/localization.dart';

String soundPresetLabel(AppLocalizations l10n, PlaybackSoundPreset preset) =>
    switch (preset) {
      PlaybackSoundPreset.vocal => l10n.soundPresetVocal,
      PlaybackSoundPreset.bass => l10n.soundPresetBass,
      PlaybackSoundPreset.warm => l10n.soundPresetWarm,
      PlaybackSoundPreset.wide => l10n.soundPresetWide,
      PlaybackSoundPreset.live => l10n.soundPresetLive,
      PlaybackSoundPreset.hall => l10n.soundPresetHall,
      PlaybackSoundPreset.tape => l10n.soundPresetTape,
      PlaybackSoundPreset.night => l10n.soundPresetNight,
      PlaybackSoundPreset.headphones => l10n.soundPresetHeadphones,
      PlaybackSoundPreset.echo => l10n.soundPresetEcho,
      PlaybackSoundPreset.tube => l10n.soundPresetTube,
      PlaybackSoundPreset.vinyl => l10n.soundPresetVinyl,
      PlaybackSoundPreset.autoPan => l10n.soundPresetAutoPan,
      PlaybackSoundPreset.deEss => l10n.soundPresetDeEss,
      PlaybackSoundPreset.tremolo => l10n.soundPresetTremolo,
      PlaybackSoundPreset.phaser => l10n.soundPresetPhaser,
      PlaybackSoundPreset.transient => l10n.soundPresetTransient,
      PlaybackSoundPreset.flanger => l10n.soundPresetFlanger,
      PlaybackSoundPreset.telephone => l10n.soundPresetTelephone,
      PlaybackSoundPreset.digital => l10n.soundPresetDigital,
      PlaybackSoundPreset.autoWah => l10n.soundPresetAutoWah,
      PlaybackSoundPreset.ringMod => l10n.soundPresetRingMod,
    };
