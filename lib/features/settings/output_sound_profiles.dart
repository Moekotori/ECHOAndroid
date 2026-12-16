import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'settings_controller.dart';

const _legacy = 'outputSoundProfiles';
const _base = 'outputSoundBase';
const _schemes = 'soundSchemes';
const _defaults = 'outputSoundDefaults';
const _active = 'activeSoundScheme';

Map<String, Object> _sound(SettingsController settings) => {
  for (final entry in settings.backupPreferences().entries)
    if (const {
          'eqOn',
          'eqPreset',
          'eqBase',
          'eqPreamp',
          'eqPortableActive',
          'peqEnabled',
          'peqBands',
          'headphoneOn',
          'headphone',
          'headphonePresetId',
          'headphonePresetAttribution',
          'headphoneConfiguration',
          'headphoneStrength',
          'soundPresetOn',
          'soundPreset',
          'balance',
          'replayGain',
          'replayGainPreamp',
          'pcmVolume',
          'equalLoudnessOn',
          'equalLoudnessReference',
          'equalLoudnessBass',
          'equalLoudnessTreble',
          'msebOn',
        }.contains(entry.key) ||
        RegExp(r'^eq[0-9]+$').hasMatch(entry.key) ||
        entry.key.startsWith('mseb.') ||
        entry.key.startsWith('channel') ||
        entry.key.startsWith('dsp') ||
        entry.key.startsWith('loudness'))
      entry.key: entry.value,
};

Map<String, Object?> _decode(String json) {
  try {
    return jsonDecode(json) as Map<String, Object?>;
  } on Object {
    return {};
  }
}

Map<String, Object> _valid(Map<String, Object> current, Object? json) {
  if (json is! Map) return {};
  final values = <String, Object>{
    for (final entry in current.entries)
      if (json[entry.key] case final Object v
          when (entry.value is num && v is num) ||
              (entry.value is bool && v is bool) ||
              (entry.value is String && v is String))
        entry.key: v is num ? v.toDouble() : v,
  };
  if (values.containsKey('headphoneOn') || values.containsKey('headphone')) {
    values.putIfAbsent('headphoneStrength', () => 100.0);
  }
  return values;
}

/// Snapshots of the local effects and the default scheme associated with each
/// output. Older per-device snapshots are still used until a default is chosen.
class OutputSoundProfiles {
  OutputSoundProfiles(this.settings);

  static const maxSchemes = 32;
  static const legacyChoice = ' ';

  final SettingsController settings;
  late final _current = _sound(settings);
  late final _saved = _decode(settings.text(_schemes));
  late final _defaultsByRoute = _decode(settings.text(_defaults));
  late final _legacyByRoute = _decode(settings.text(_legacy));
  late final _baseSound = _valid(_current, _decode(settings.text(_base)));

  Iterable<String> get names => _saved.keys;

  String? get activeName {
    final preferred = settings.text(_active);
    if (mapEquals(_current, _values(preferred))) return preferred;
    for (final name in names) {
      if (mapEquals(_current, _values(name))) return name;
    }
    return null;
  }

  Map<String, Object> _values(String name) => _valid(_current, _saved[name]);

  /// Snapshot used by momentary audition. An empty name uses the current sound.
  Map<String, Object> auditionValues(String name) => {
    ..._current,
    ..._values(name),
  };

  Map<String, Object> get originalAuditionValues => {
    ..._current,
    'eqOn': false,
    'headphoneOn': false,
    'soundPresetOn': false,
    'balance': 0.0,
    'channelRoutingOn': false,
    'msebOn': false,
    'replayGain': '关',
    'dspLimiter': false,
    'dspCompressor': 'off',
    'dspStereo': 'off',
    'equalLoudnessOn': false,
  };

  Map<String, Object> _legacyValues(String? route) =>
      _valid(_current, _legacyByRoute[route]);

  bool hasLegacy(String? route) => _legacyValues(route).isNotEmpty;

  String defaultChoice(String? route) {
    final selected = _defaultsByRoute[route];
    if (selected is String) return _saved.containsKey(selected) ? selected : '';
    return hasLegacy(route) ? legacyChoice : '';
  }

  void save(String name) {
    if (name.trim().isEmpty ||
        (!_saved.containsKey(name) && _saved.length >= maxSchemes)) {
      return;
    }
    settings.setAll({
      _schemes: jsonEncode({..._saved, name: _current}),
      _active: name,
    });
  }

  void apply(String name) {
    final values = _values(name);
    if (values.isNotEmpty) settings.setAll({...values, _active: name});
  }

  void rename(String name, String replacement) {
    if (!_saved.containsKey(name) ||
        _saved.containsKey(replacement) ||
        replacement.trim().isEmpty) {
      return;
    }
    settings.setAll({
      _schemes: jsonEncode({
        for (final entry in _saved.entries)
          (entry.key == name ? replacement : entry.key): entry.value,
      }),
      _defaults: jsonEncode({
        for (final entry in _defaultsByRoute.entries)
          entry.key: entry.value == name ? replacement : entry.value,
      }),
      if (settings.text(_active) == name) _active: replacement,
    });
  }

  void remove(String name, String? currentRoute) {
    final defaults = {..._defaultsByRoute};
    for (final entry in _defaultsByRoute.entries) {
      if (entry.value != name) continue;
      if (hasLegacy(entry.key)) {
        defaults[entry.key] = '';
      } else {
        defaults.remove(entry.key);
      }
    }
    settings.setAll({
      _schemes: jsonEncode({..._saved}..remove(name)),
      _defaults: jsonEncode(defaults),
      if (defaultChoice(currentRoute) == name) ..._routeChanges(const {}),
      if (settings.text(_active) == name) _active: '',
    });
  }

  void setDefault(String route, String choice) {
    if (choice.isNotEmpty &&
        !_saved.containsKey(choice) &&
        (choice != legacyChoice || !hasLegacy(route))) {
      return;
    }
    if (defaultChoice(route) == choice) return;
    final defaults = {..._defaultsByRoute};
    if (choice == legacyChoice || (choice.isEmpty && !hasLegacy(route))) {
      defaults.remove(route);
    } else {
      defaults[route] = choice;
    }
    settings.setAll({
      _defaults: jsonEncode(defaults),
      ..._defaultChanges(route, choice),
    });
  }

  Map<String, Object> _defaultChanges(String? route, String choice) => {
    ..._routeChanges(
      choice == legacyChoice ? _legacyValues(route) : _values(choice),
    ),
    if (_saved.containsKey(choice)) _active: choice,
  };

  Map<String, Object> _routeChanges(Map<String, Object> saved) {
    if (saved.isEmpty) {
      return _baseSound.isEmpty ? const {} : {..._baseSound, _base: '{}'};
    }
    return {
      ..._baseSound,
      ...saved,
      if (_baseSound.isEmpty) _base: jsonEncode(_current),
    };
  }

  void applyDeviceDefault(String? route) =>
      settings.setAll(_defaultChanges(route, defaultChoice(route)));
}
