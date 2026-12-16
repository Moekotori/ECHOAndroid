import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Stable parameter order used by Android's MSEB processor and preset files.
enum PlaybackMsebBand {
  temperature,
  bassExtension,
  bassTexture,
  noteThickness,
  voice,
  femaleOvertones,
  sibilanceLf,
  sibilanceHf,
  impulseResponse,
  air,
}

/// Reads the original Android installation's tuning and named preset bank.
/// The old store is read-only and the caller owns subsequent edits.
Future<Map<String, Object>> readLegacyMsebSettings() async {
  const channel = MethodChannel('app.echo.platform/library');
  final data = await channel.invokeMapMethod<String, Object?>('readLegacyMseb');
  final values = data?['values'];
  return {
    if (data?['enabled'] case final bool enabled) 'msebOn': enabled,
    if (values is List && values.length == PlaybackMsebBand.values.length)
      for (final band in PlaybackMsebBand.values)
        if (values[band.index] case final num v when v.isFinite)
          'mseb.${band.name}': v.clamp(-100, 100).toDouble(),
    if (data?['presets'] case final String presets) 'msebUserPresets': presets,
  };
}

@immutable
final class PlaybackMsebValues {
  PlaybackMsebValues(Iterable<double> values)
    : values = List.unmodifiable(values);

  final List<double> values;

  @override
  bool operator ==(Object other) =>
      other is PlaybackMsebValues && listEquals(other.values, values);

  @override
  int get hashCode => Object.hashAll(values);
}

enum PlaybackChannelMode { off, sum, left, right }

typedef PlaybackChannelRouting = ({
  bool enabled,
  PlaybackChannelMode mode,
  bool swap,
  bool constantPower,
  PlaybackChannelCalibration left,
  PlaybackChannelCalibration right,
});

typedef PlaybackChannelCalibration = ({
  double gainDb,
  bool invert,
  double delayMs,
  (double, double, double) toneDb,
});

typedef PlaybackLoudness = ({
  double volumeDb,
  double replayGainPreampDb,
  ({double referenceDb, double bassDb, double trebleDb})? compensation,
});
