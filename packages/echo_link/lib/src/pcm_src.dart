enum LinkPcmSrcStatus {
  off,
  active,
  ready,
  idle,
  unchanged,
  pending,
  incompatible,
  bypassed,
  dsd,
  direct,
  external,
}

typedef LinkPcmChoice = ({String id, String name});

class LinkPcmSrc {
  LinkPcmSrc.fromJson(Map json)
    : status = _status(json['status']),
      capability = _status(json['capability']),
      inputHz = (json['inputHz'] as num?)?.toInt(),
      targetHz = (json['targetHz'] as num?)?.toInt(),
      activeHz = (json['activeHz'] as num?)?.toInt(),
      deviceHz = (json['deviceHz'] as num?)?.toInt(),
      engine = json['engine'] as String?,
      backend = json['backend'] as String?,
      activeBackend = json['activeBackend'] as String?,
      fallback = json['fallback'] == true,
      latencyMs = (json['latencyMs'] as num?)?.toDouble(),
      activeDitherBits = (json['activeDitherBits'] as num?)?.toInt(),
      targets = Map.unmodifiable({
        for (final Map rate in json['rates'] as List? ?? [])
          rate['id'] as String: (rate['targetHz'] as num?)?.toInt(),
      }),
      presets = _choices(json['presets']),
      activePreset = json['activePreset'] as String?,
      filters = _choices(json['filters']),
      filter1x = json['filter1x'] as String?,
      filterNx = json['filterNx'] as String?,
      ditherModes = _choices(json['ditherModes']),
      dither = json['dither'] as String?,
      ditherDepth = json['ditherDepth'] as String?;

  static LinkPcmSrcStatus _status(Object? value) =>
      LinkPcmSrcStatus.values
          .where((status) => status.name == value)
          .firstOrNull ??
      LinkPcmSrcStatus.pending;

  static List<LinkPcmChoice> _choices(Object? json) => List.unmodifiable(
    (json as List? ?? []).cast<Map>().map(
      (item) => (id: item['id'] as String, name: item['name'] as String),
    ),
  );

  final LinkPcmSrcStatus status, capability;
  final int? inputHz, targetHz, activeHz, deviceHz, activeDitherBits;
  final String? engine, backend, activeBackend;
  final bool fallback;
  final double? latencyMs;
  final Map<String, int?> targets;
  final List<LinkPcmChoice> presets, filters, ditherModes;
  final String? activePreset, filter1x, filterNx, dither, ditherDepth;
}
