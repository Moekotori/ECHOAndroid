import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/localization.dart';
import 'output_info.dart';
import 'settings_controller.dart';

const pcmUpsamplingKey = 'pcmUpsampling';
const pcmVoicingKey = 'pcmVoicing';
const pcmReconstructionKey = 'pcmReconstruction';

bool get supportsPcmUpsampling => defaultTargetPlatform != TargetPlatform.iOS;

List<(String, String)> pcmUpsamplingChoices(AppLocalizations l10n) => [
  (LocalPcmUpsamplingMode.off.name, l10n.pcmUpsamplingOffDetail),
  (LocalPcmUpsamplingMode.doubleRate.name, l10n.pcmUpsamplingDoubleDetail),
  (
    LocalPcmUpsamplingMode.quadrupleRate.name,
    l10n.pcmUpsamplingQuadrupleDetail,
  ),
];

String pcmUpsamplingLabel(AppLocalizations l10n, LocalPcmUpsamplingMode mode) =>
    mode == LocalPcmUpsamplingMode.off ? l10n.offShort : '${mode.factor}×';

List<(String, String)> pcmVoicingChoices(AppLocalizations l10n) => [
  for (final voicing in LocalPcmVoicing.values)
    (voicing.name, pcmVoicingDetail(l10n, voicing)),
];

String pcmVoicingLabel(AppLocalizations l10n, LocalPcmVoicing voicing) =>
    switch (voicing) {
      LocalPcmVoicing.reference => l10n.pcmVoicingReference,
      LocalPcmVoicing.warm => l10n.pcmVoicingWarm,
      LocalPcmVoicing.clear => l10n.pcmVoicingClear,
    };

String pcmVoicingDetail(AppLocalizations l10n, LocalPcmVoicing voicing) =>
    switch (voicing) {
      LocalPcmVoicing.reference => l10n.pcmVoicingReferenceDetail,
      LocalPcmVoicing.warm => l10n.pcmVoicingWarmDetail,
      LocalPcmVoicing.clear => l10n.pcmVoicingClearDetail,
    };

List<(String, String)> pcmReconstructionChoices(AppLocalizations l10n) => [
  (LocalPcmReconstruction.kaiser.name, l10n.pcmReconstructionKaiserDetail),
  (LocalPcmReconstruction.echoFir.name, l10n.pcmReconstructionEchoDetail),
];

String pcmReconstructionLabel(
  AppLocalizations l10n,
  LocalPcmReconstruction filter,
) => switch (filter) {
  LocalPcmReconstruction.kaiser => l10n.pcmReconstructionKaiser,
  LocalPcmReconstruction.echoFir => l10n.pcmReconstructionEcho,
};

String pcmReconstructionReadout(
  AppLocalizations l10n,
  LocalPcmUpsamplingReadout data,
) {
  if (data.reconstruction == LocalPcmReconstruction.kaiser) {
    return l10n.pcmUpsamplingFilterValue;
  }
  final firstTaps = data.sourceRateHz < 50000 ? 767 : 255;
  final taps = data.factor == 4 ? '$firstTaps + 255' : '$firstTaps';
  return l10n.pcmReconstructionFirReadout(taps);
}

String pcmUpsamplingStatus(
  AppLocalizations l10n,
  SettingsController settings,
  OutputInfo output,
) {
  if (settings.pcmUpsampling == LocalPcmUpsamplingMode.off) {
    return l10n.offShort;
  }
  if (settings.flag('usbExclusive') && settings.flag('bitPerfect')) {
    return l10n.pcmUpsamplingBitPerfect;
  }
  final readout = output.pcmUpsampling;
  if (readout == null) return l10n.pcmUpsamplingWaiting;
  if (readout.factor == 1) return l10n.pcmUpsamplingOriginal;
  return '${readout.factor}× · ${formatSampleRate(readout.outputRateHz)}';
}

String pcmUpsamplingFallbackLabel(
  AppLocalizations l10n,
  LocalPcmUpsamplingFallback fallback,
) => switch (fallback) {
  LocalPcmUpsamplingFallback.rateLimit => l10n.pcmUpsamplingRateLimit,
  LocalPcmUpsamplingFallback.unsupportedRate =>
    l10n.pcmUpsamplingUnsupportedRate,
  LocalPcmUpsamplingFallback.outputRejected => l10n.pcmUpsamplingOutputRejected,
  LocalPcmUpsamplingFallback.converterUnavailable =>
    l10n.pcmUpsamplingConverterUnavailable,
};
