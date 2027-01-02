import 'package:flutter/services.dart';

import '../player/player_controller.dart';

const duoCommandTimeout = Duration(seconds: 5);

const duoBridge = BasicMessageChannel<Object?>(
  'app.echo/duo_bridge',
  StandardMessageCodec(),
);

/// Only display metadata crosses to engine B. The index, not the track id, is
/// the identity of a row within a revision (queues can contain duplicates).
typedef DeckTrack = ({String id, String title, String artist, int durationMs});

class DeckQueue {
  DeckQueue.fromMap(Map data)
    : revision = data['revision'] as int,
      current = data['currentIndex'] as int?,
      tracks = [
        for (final item in data['items'] as List)
          (
            id: item['id'] as String,
            title: item['title'] as String,
            artist: item['artist'] as String,
            durationMs: item['durationMs'] as int,
          ),
      ];

  DeckQueue.withIndex(DeckQueue previous, this.current)
    : revision = previous.revision,
      tracks = previous.tracks;

  final int revision;
  final int? current;
  final List<DeckTrack> tracks;

  int get initialSelection => hasValidCurrent ? current! : -1;

  bool get hasValidCurrent =>
      tracks.isNotEmpty &&
      current != null &&
      current! >= 0 &&
      current! < tracks.length;
}

class DeckAnchor {
  DeckAnchor.fromMap(Map data)
    : seq = data['seq'] as int,
      revision = data['revision'] as int,
      current = data['currentIndex'] as int?,
      duration = data['durationMs'] as int,
      _position = data['positionMs'] as int,
      speed = (data['speed'] as num).toDouble(),
      playing = data['playing'] == true,
      buffering = data['buffering'] == true,
      playIntent =
          data['playIntent'] as bool? ??
          (data['playing'] == true || data['buffering'] == true),
      hasTrack = data['hasTrack'] == true,
      canSeek = data['canSeek'] == true,
      hasNext = data['hasNext'] == true,
      hasPrevious = data['hasPrevious'] == true,
      playMode =
          PlayMode.values.asNameMap()[data['playMode']] ?? PlayMode.loopAll,
      canCycleMode = data['canCycleMode'] is bool
          ? data['canCycleMode'] as bool
          : true;

  final int seq, revision, duration, _position;
  final int? current;
  final double speed;
  final bool playing, buffering, hasTrack, canSeek, hasNext, hasPrevious;
  final bool playIntent;

  /// One of the single screen's play modes; an unknown or missing name falls
  /// back to its default, so an older host never breaks the deck.
  final PlayMode playMode;

  /// False on radio and podcasts, which have no play mode; missing means yes.
  final bool canCycleMode;
  final _elapsed = Stopwatch()..start();

  bool get moving => playing && !buffering && hasTrack;
  int get position => at(_elapsed.elapsedMilliseconds);
  int at(int elapsedMs) {
    final value = _position + (moving ? (elapsedMs * speed).round() : 0);
    return duration > 0 ? value.clamp(0, duration) : value;
  }
}

/// Where audio is going right now. The main engine translates every string
/// with the same texts as the single-screen player, so the deck only lays
/// them out.
class DeckOutput {
  DeckOutput.fromMap(Map data)
    : device = data['device'] as String,
      mode = data['mode'] as String,
      format = data['format'] as String?,
      usb = data['usb'] == true,
      exclusive = data['exclusive'] == true;

  final String device, mode;

  /// Null while paused: native reports no format then, and none is inferred.
  final String? format;
  final bool usb, exclusive;

  @override
  bool operator ==(Object other) =>
      other is DeckOutput &&
      other.device == device &&
      other.mode == mode &&
      other.format == format &&
      other.usb == usb &&
      other.exclusive == exclusive;

  @override
  int get hashCode => Object.hash(device, mode, format, usb, exclusive);
}

class DeckSignalEnd {
  DeckSignalEnd.fromMap(Map data)
    : label = data['label'] as String,
      value = data['value'] as String,
      detail = data['detail'] as String;

  final String label, value, detail;
}

class DeckSignalFact {
  DeckSignalFact.fromMap(Map data)
    : label = data['label'] as String,
      value = data['value'] as String,
      muted = data['muted'] == true;

  final String label, value;

  /// Set but inactive right now, or not reported by the player.
  final bool muted;
}

class DeckSignalStage {
  DeckSignalStage.fromMap(Map data)
    : kind = data['kind'] as String,
      title = data['title'] as String,
      value = data['value'] as String,
      format = data['format'] as String,
      mark = data['mark'] as String,
      integrity = data['integrity'] as String,
      facts = [
        for (final fact in data['facts'] as List)
          DeckSignalFact.fromMap(fact as Map),
      ];

  /// `source`, `decode`, `process`, `resample`, `link` or `output`.
  final String kind;

  /// `pass`, `changes` or `bypassed`.
  final String mark;

  /// `intact`, `altered` or `unknown`.
  final String integrity;
  final String title, value, format;
  final List<DeckSignalFact> facts;
}

/// The signal path as plain text, answer to a `query` for `signalPath`.
class DeckSignalPath {
  DeckSignalPath.fromMap(Map data)
    : verdict = data['verdict'] as String,
      integrity = data['integrity'] as String,
      source = DeckSignalEnd.fromMap(data['source'] as Map),
      output = DeckSignalEnd.fromMap(data['output'] as Map),
      stages = [
        for (final stage in data['stages'] as List)
          DeckSignalStage.fromMap(stage as Map),
      ];

  /// One-line conclusion, e.g. `Bit-Perfect`.
  final String verdict;
  final List<DeckSignalStage> stages;

  /// Format at both ends, compared side by side above the stages.
  final DeckSignalEnd source, output;

  /// `intact`, `altered` or `unknown`.
  final String integrity;
}

/// The rows of the USB diagnostics page, in display order. The name is the
/// key a row's fold state lives under, like a stage's `kind` is.
enum DeckUsbRow {
  device,
  transport,
  format,
  bitPerfect,
  volume,
  transfer,
  errors,
}

/// Raw USB diagnostics, answer to a `query` for `usbDiagnostics`. Native
/// hands the map over as it is, and it is routinely partial: fields appear
/// once the DAC does, and most of them only inside an exclusive session.
/// Every read is therefore defensive — a missing or mistyped field is an
/// empty row, never a thrown answer.
class DeckUsbDiagnostics {
  DeckUsbDiagnostics.fromMap(this._data);

  final Map _data;

  String? get device => _string('device');
  int? get vendorId => _int('vendorId');
  int? get productId => _int('productId');

  /// Where the audio comes over: e.g. `usbExclusive`.
  String? get transport => _string('transport');

  /// A name or a number depending on the device, shown as it comes.
  Object? get audioClass => _data['audioClass'];
  int? get interfaceCount => _int('interfaceCount');
  int? get streamingInterfaceCount => _int('streamingInterfaceCount');
  String? get endpointSummary => _string('endpointSummary');
  String? get descriptorError => _string('descriptorError');
  String? get requestError => _string('requestError');
  int? get requestedRate => _int('requestedRate');

  /// A native enum name, shown as-is, like the single screen does.
  String? get bitPerfect => _string('bitPerfect');
  List<int>? get supportedRates => _ints('supportedRates');
  List<int>? get supportedDepths => _ints('supportedDepths');
  List<int>? get supportedChannels => _ints('supportedChannels');

  /// Null while no volume state is known, empty alongside the device.
  Map? get volume => _map('volume');

  /// The exclusive transfer statistics. Null with no session to sample.
  Map? get transfer => _map('transfer');
  List<Map> get rules => [
    for (final rule in (_data['rules'] as List? ?? const []))
      if (rule is Map) rule,
  ];

  bool get hasDevice => device != null;

  String? _string(String key) {
    final value = _data[key];
    return value is String ? value : null;
  }

  int? _int(String key) {
    final value = _data[key];
    return value is int ? value : null;
  }

  List<int>? _ints(String key) {
    final value = _data[key];
    return value is List
        ? [
            for (final item in value)
              if (item is int) item,
          ]
        : null;
  }

  Map? _map(String key) {
    final value = _data[key];
    return value is Map ? value : null;
  }
}
