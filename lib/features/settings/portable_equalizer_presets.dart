import 'dart:convert';

import 'settings_controller.dart';
import 'local_audio_capabilities.dart';

const portableEqBank = 'eqPortablePresets';
const portableEqActive = 'eqPortableActive';

List<Map<String, Object?>> portableEqPresets(SettingsController settings) {
  try {
    final raw = jsonDecode(settings.text(portableEqBank));
    if (raw is! List) return const [];
    return [
      for (final row in raw.take(64))
        if (row
            case {
              'id': final String id,
              'name': final String _,
              'code': final String code,
            }
            when id.isNotEmpty &&
                code.startsWith('ECHOEQ1.') &&
                code.length < 17000)
          Map<String, Object?>.from(row),
    ];
  } on FormatException {
    return const [];
  }
}

Map<String, Object?>? activePortableEq(SettingsController settings) {
  if (isIosAudioHost) return null;
  final id = settings.text(portableEqActive);
  if (id.isEmpty) return null;
  return portableEqPresets(
    settings,
  ).where((row) => row['id'] == id).firstOrNull;
}
