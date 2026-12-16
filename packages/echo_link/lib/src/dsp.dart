import 'pcm_src.dart';

export 'pcm_src.dart';

enum LinkDspRoute { local, idle, direct, external }

enum LinkDspAction {
  bypass,
  equalizer,
  preset,
  listeningScene,
  preamp,
  headroom,
  limiter,
  limiterCeiling,
  limiterRelease,
  bandGain,
  bandFrequency,
  bandQ,
  bandEnabled,
  bandFilter,
  moduleSetting,
}

class LinkDspChange {
  const LinkDspChange(this.action, this.value, {this.band})
    : module = null,
      field = null;

  const LinkDspChange.module(this.module, this.field, this.value, {this.band})
    : action = LinkDspAction.moduleSetting;

  final LinkDspAction action;
  final Object? value;
  final int? band;
  final String? module, field;

  Map<String, Object?> toJson(String target) => {
    'target': target,
    'action': action.name,
    'value': value,
    'band': ?band,
    'module': ?module,
    'field': ?field,
  };
}

class LinkDspBand {
  const LinkDspBand({
    required this.frequencyHz,
    required this.gainDb,
    required this.q,
    required this.enabled,
    required this.filterType,
  });

  factory LinkDspBand.fromJson(Map json) => LinkDspBand(
    frequencyHz: (json['frequencyHz'] as num).toDouble(),
    gainDb: (json['gainDb'] as num).toDouble(),
    q: (json['q'] as num).toDouble(),
    enabled: json['enabled'] == true,
    filterType: json['filterType'] as String,
  );

  final double frequencyHz, gainDb, q;
  final bool enabled;
  final String filterType;

  bool get hasGain => switch (filterType) {
    'peaking' || 'lowShelf' || 'highShelf' => true,
    _ => false,
  };
}

typedef LinkDspChoice = ({String id, String name});
typedef LinkDspLabel = ({String zh, String en});
typedef LinkDspModuleChoice = ({String id, LinkDspLabel label});
typedef LinkDspRange = ({double min, double max, double step, String unit});

LinkDspLabel _label(Map json) =>
    (zh: json['zh'] as String, en: json['en'] as String);

enum LinkDspControlType { toggle, number, choice }

class LinkDspControl {
  LinkDspControl.fromJson(Map json)
    : id = json['id'] as String,
      label = _label(json),
      type = LinkDspControlType.values.byName(json['type'] as String),
      value = json['value'],
      band = (json['band'] as Map?)?['index'] as int?,
      bandLabel = switch (json['band']) {
        final Map band => _label(band),
        _ => null,
      },
      range = switch (json['range']) {
        final Map range => (
          min: (range['min'] as num).toDouble(),
          max: (range['max'] as num).toDouble(),
          step: (range['step'] as num).toDouble(),
          unit: range['unit'] as String,
        ),
        _ => null,
      },
      options = List.unmodifiable(
        (json['options'] as List? ?? []).cast<Map>().map(
          (option) => (id: option['id'] as String, label: _label(option)),
        ),
      );

  final String id;
  final LinkDspLabel label;
  final LinkDspControlType type;
  final Object? value;
  final int? band;
  final LinkDspLabel? bandLabel;
  final LinkDspRange? range;
  final List<LinkDspModuleChoice> options;
}

class LinkDspModule {
  LinkDspModule.fromJson(Map json)
    : id = json['id'] as String,
      label = _label(json),
      detail = json['detail'] as String?,
      controls = List.unmodifiable(
        (json['controls'] as List).cast<Map>().map(LinkDspControl.fromJson),
      );

  final String id;
  final LinkDspLabel label;
  final String? detail;
  final List<LinkDspControl> controls;
}

class LinkDspState {
  const LinkDspState({
    required this.target,
    this.outputName,
    required this.route,
    required this.bypassed,
    this.bitPerfect = false,
    this.comparing = false,
    required this.equalizerEnabled,
    required this.bands,
    required this.responseDb,
    required this.preampDb,
    required this.headroomDb,
    required this.limiterEnabled,
    required this.limiterCeilingDb,
    required this.limiterReleaseMs,
    this.presets = const [],
    this.scenes = const [],
    this.activePreset,
    this.activeScene,
    this.modules = const [],
    this.pcmSrc,
  });

  factory LinkDspState.fromJson(Map<String, dynamic> json) {
    final output = json['output'] as Map;
    final mode = json['mode'] as Map;
    final eq = json['equalizer'] as Map?;
    final limiter = json['limiter'] as Map;
    return LinkDspState(
      target: json['target'] as String,
      outputName: output['name'] as String?,
      route: LinkDspRoute.values.byName(output['route'] as String),
      bypassed: mode['bypassed'] == true,
      bitPerfect: mode['bitPerfect'] == true,
      comparing: mode['comparing'] == true,
      equalizerEnabled: eq?['enabled'] == true,
      bands: List.unmodifiable(
        (eq?['bands'] as List? ?? []).cast<Map>().map(LinkDspBand.fromJson),
      ),
      responseDb: List.unmodifiable(
        (json['responseDb'] as List? ?? []).cast<num>().map(
          (v) => v.toDouble(),
        ),
      ),
      preampDb: (eq?['preampDb'] as num?)?.toDouble() ?? 0,
      headroomDb: (json['headroomDb'] as num).toDouble(),
      limiterEnabled: limiter['enabled'] == true,
      limiterCeilingDb: (limiter['ceilingDb'] as num?)?.toDouble(),
      limiterReleaseMs: (limiter['releaseMs'] as num).toDouble(),
      presets: _choices(json['presets'] as List),
      scenes: _choices(json['scenes'] as List),
      activePreset: json['activePreset'] as String?,
      activeScene: json['activeScene'] as String?,
      pcmSrc: switch (json['pcmSrc']) {
        final Map value => LinkPcmSrc.fromJson(value),
        _ => null,
      },
      modules: List.unmodifiable(
        (json['modules'] as List? ?? []).cast<Map>().map(
          LinkDspModule.fromJson,
        ),
      ),
    );
  }

  static List<LinkDspChoice> _choices(List choices) => List.unmodifiable(
    choices.cast<Map>().map(
      (entry) => (id: entry['id'] as String, name: entry['name'] as String),
    ),
  );

  final String target;
  final String? outputName;
  final LinkDspRoute route;
  final bool bypassed, bitPerfect, comparing, equalizerEnabled, limiterEnabled;
  final List<LinkDspBand> bands;
  final List<double> responseDb;
  final double preampDb, headroomDb, limiterReleaseMs;
  final double? limiterCeilingDb;
  final List<LinkDspChoice> presets, scenes;
  final String? activePreset, activeScene;
  final List<LinkDspModule> modules;
  final LinkPcmSrc? pcmSrc;
}
