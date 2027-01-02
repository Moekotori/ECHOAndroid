import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cloud_library.dart';
import 'playback_audio_effects.dart';

enum LocalAudioOutput {
  system,
  usbDisconnected,
  usbPermissionRequired,
  usbPermissionPending,
  usbReady,
  usbExclusive,
  bitPerfect,
}

enum LocalDsdMode { auto, native, dop, pcm }

enum LocalPcmUpsamplingMode {
  off(1),
  doubleRate(2),
  quadrupleRate(4);

  const LocalPcmUpsamplingMode(this.factor);
  final int factor;
}

enum LocalPcmVoicing { reference, warm, clear }

enum LocalPcmReconstruction { kaiser, echoFir }

enum LocalPcmUpsamplingFallback {
  rateLimit,
  unsupportedRate,
  outputRejected,
  converterUnavailable,
}

typedef LocalPcmUpsamplingReadout = ({
  LocalPcmUpsamplingMode mode,
  int sourceRateHz,
  int outputRateHz,
  int factor,
  LocalPcmUpsamplingFallback? fallback,
  LocalPcmVoicing voicing,
  LocalPcmReconstruction reconstruction,
});

LocalPcmUpsamplingReadout? _pcmUpsamplingReadout(Map<Object?, Object?> event) {
  if (event['output'] != LocalAudioOutput.usbExclusive.name ||
      event['playing'] != true ||
      event['speedLocked'] == true ||
      event['dsdMode'] != null) {
    return null;
  }
  if (event['pcmUpsampling'] case {
    'mode': final String modeId,
    'sourceRateHz': final int source,
    'outputRateHz': final int output,
    'factor': final int factor,
  }) {
    final mode = LocalPcmUpsamplingMode.values.asNameMap()[modeId];
    if (mode == null ||
        mode == LocalPcmUpsamplingMode.off ||
        source <= 0 ||
        output <= 0 ||
        output != event['sampleRateHz'] ||
        (factor != 1 &&
            (factor != 2 && factor != 4 ||
                factor > mode.factor ||
                output != source * factor))) {
      return null;
    }
    final data = event['pcmUpsampling'] as Map;
    return (
      mode: mode,
      sourceRateHz: source,
      outputRateHz: output,
      factor: factor,
      fallback: LocalPcmUpsamplingFallback.values.asNameMap()[data['fallback']],
      voicing: factor > 1
          ? LocalPcmVoicing.values.asNameMap()[data['voicing']] ??
                LocalPcmVoicing.reference
          : LocalPcmVoicing.reference,
      reconstruction: factor > 1
          ? LocalPcmReconstruction.values.asNameMap()[data['reconstruction']] ??
                LocalPcmReconstruction.kaiser
          : LocalPcmReconstruction.kaiser,
    );
  }
  return null;
}

enum LocalSmartTransitionStage {
  idle,
  bypassed,
  analyzing,
  waiting,
  preparing,
  armed,
  mixing,
  failed,
}

enum LocalShuffleRule {
  complete(null),
  allowRepeats(0),
  avoidRecent(25),
  avoidRecent100(100);

  const LocalShuffleRule(this.recentCount);

  /// Full-library shuffle keeps the previously chosen avoidance window.
  final int? recentCount;
}

typedef LocalUpcomingTrack = ({
  String id,
  String? title,
  String? artist,
  String? album,
  Duration duration,
});

@immutable
final class LocalLinkTrack {
  const LocalLinkTrack({
    required this.sourceKey,
    required this.trackId,
    required this.url,
    required this.title,
    required this.artist,
    required this.duration,
    this.album,
    this.clipStart = Duration.zero,
    this.clipEnd,
  });

  final String sourceKey, trackId, title, artist;
  final String? album;
  final Uri url;
  final Duration duration, clipStart;
  final Duration? clipEnd;

  Map<String, Object?> get playbackArguments => {
    'sourceKey': sourceKey,
    'trackId': trackId,
    'url': url.toString(),
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': duration.inMilliseconds,
    'clipStartMs': clipStart.inMilliseconds,
    'clipEndMs': clipEnd?.inMilliseconds,
    'clipStartUs': clipStart.inMicroseconds,
    'clipEndUs': clipEnd?.inMicroseconds,
  };
}

enum LocalPcmDspState { pending, unavailable, idle, processing }

@immutable
final class LocalPlaybackSnapshot {
  static final _dsdModes = LocalDsdMode.values.asNameMap();
  static final _transitionStages = LocalSmartTransitionStage.values.asNameMap();

  const LocalPlaybackSnapshot({
    this.trackId,
    this.playlistId,
    this.playlistMemberId,
    this.queueRevision = 0,
    this.shuffleRevision,
    this.abLoop,
    this.queueIndex,
    this.repeat,
    this.shuffle = false,
    this.smartRadioSupported = false,
    this.smartRadio = false,
    this.smartRadioLoading = false,
    this.smartRadioStrategy = 'similar',
    this.upcoming = const [],
    this.sleepTimerMinutes = 0,
    this.linkTrackId,
    this.linkSourceKey,
    this.navidromeSong,
    this.remoteCover,
    this.sourceMetadataReady = false,
    this.sourceMimeType,
    this.sourceSampleRateHz,
    this.decoderName,
    this.localTagNumbers,
    this.title,
    this.artist,
    this.album,
    this.hasArtwork = false,
    this.artworkUrl,
    this.playing = false,
    this.buffering = false,
    this.ended = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.speed = 1,
    this.nightcore = false,
    this.speedLocked = false,
    this.hasNext = false,
    this.hasPrevious = false,
    this.shuffledNext,
    this.shuffledNextIndex,
    this.previousTitle,
    this.nextTitle,
    this.exclusive = false,
    this.output = LocalAudioOutput.system,
    this.deviceName,
    this.usbDeviceKey,
    this.dspState,
    this.dspSampleRateHz,
    this.dspChannels,
    this.dspReplayGainDb,
    this.audioRouteKey,
    this.audioRouteKind,
    this.audioRouteName,
    this.sampleRateHz,
    this.bitDepth,
    this.dsdMode,
    this.dsdRateHz,
    this.pcmUpsampling,
    this.smartTransitionStage = LocalSmartTransitionStage.idle,
    this.smartTransitionReason,
    this.error,
  });

  factory LocalPlaybackSnapshot.fromMap(Map<Object?, Object?> value) =>
      LocalPlaybackSnapshot(
        trackId: value['trackId'] as String?,
        playlistId: value['playlistId'] as String?,
        playlistMemberId: value['playlistMemberId'] as int?,
        queueRevision: value['queueRevision'] as int? ?? 0,
        shuffleRevision: value['shuffleRevision'] as int?,
        abLoop: switch (value['abLoop']) {
          final Map<Object?, Object?> loop => (
            startMs: loop['startMs'] as int,
            endMs: loop['endMs'] as int,
          ),
          _ => null,
        },
        queueIndex: value['queueIndex'] as int?,
        repeat: switch (value['repeat']) {
          'off' => LocalRepeatMode.off,
          'one' => LocalRepeatMode.one,
          'all' => LocalRepeatMode.all,
          _ => null,
        },
        shuffle: value['shuffle'] == true,
        smartRadioSupported: value['smartRadioSupported'] == true,
        smartRadio: value['smartRadio'] == true,
        smartRadioLoading: value['smartRadioLoading'] == true,
        smartRadioStrategy: value['smartRadioStrategy'] as String? ?? 'similar',
        upcoming: [
          for (final row
              in (value['upcoming'] as List? ?? const []).cast<Map>())
            (
              id: row['id'] as String,
              title: row['title'] as String? ?? '',
              artist: row['artist'] as String? ?? '',
            ),
        ],
        sleepTimerMinutes: value['sleepTimerMinutes'] as int? ?? 0,
        linkTrackId: value['linkTrackId'] as String?,
        linkSourceKey: value['linkSourceKey'] as String?,
        navidromeSong: _cloudResource(value['navidromeSong']),
        remoteCover: _cloudResource(value['remoteCover']),
        sourceMetadataReady: value['sourceMetadataReady'] == true,
        sourceMimeType: value['sourceMimeType'] as String?,
        sourceSampleRateHz: value['sourceSampleRateHz'] as int?,
        decoderName: value['decoderName'] as String?,
        localTagNumbers: value['localTagsUpdated'] == true
            ? (
                track: value['tagTrackNumber'] as int?,
                disc: value['tagDiscNumber'] as int?,
                year: value['tagYear'] as int?,
              )
            : null,
        title: value['title'] as String?,
        artist: value['artist'] as String?,
        album: value['album'] as String?,
        hasArtwork: value['hasArtwork'] == true,
        artworkUrl: value['artworkUrl'] as String?,
        playing: value['playing'] as bool,
        buffering: value['buffering'] as bool,
        ended: value['ended'] as bool? ?? false,
        position: Duration(milliseconds: value['positionMs'] as int),
        duration: Duration(milliseconds: value['durationMs'] as int),
        speed: (value['speed'] as num).toDouble(),
        nightcore: value['nightcore'] == true,
        speedLocked: value['speedLocked'] == true,
        hasNext: value['hasNext'] as bool,
        hasPrevious: value['hasPrevious'] as bool,
        previousTitle: value['previousTitle'] as String?,
        nextTitle: value['nextTitle'] as String?,
        shuffledNextIndex: value['shuffledNextIndex'] as int?,
        shuffledNext: switch (value['shuffledNext']) {
          final Map<Object?, Object?> next => (
            id: next['id'] as String,
            title: next['title'] as String?,
            artist: next['artist'] as String?,
            album: next['album'] as String?,
            duration: Duration(milliseconds: next['durationMs'] as int),
          ),
          _ => null,
        },
        exclusive: value['exclusive'] as bool,
        output: LocalAudioOutput.values.byName(value['output'] as String),
        deviceName: value['deviceName'] as String?,
        usbDeviceKey: value['usbDeviceKey'] as String?,
        dspState: LocalPcmDspState.values.asNameMap()[value['dspState']],
        dspSampleRateHz: value['dspSampleRateHz'] as int?,
        dspChannels: value['dspChannels'] as int?,
        dspReplayGainDb: (value['dspReplayGainDb'] as num?)?.toDouble(),
        audioRouteKey: value['audioRouteKey'] as String?,
        audioRouteKind: value['audioRouteKind'] as String?,
        audioRouteName: value['audioRouteName'] as String?,
        sampleRateHz: value['sampleRateHz'] as int?,
        bitDepth: value['bitDepth'] as int?,
        dsdMode: _dsdModes[value['dsdMode']],
        dsdRateHz: value['dsdRateHz'] as int?,
        pcmUpsampling: _pcmUpsamplingReadout(value),
        smartTransitionStage:
            _transitionStages[value['smartTransitionStage']] ??
            LocalSmartTransitionStage.idle,
        smartTransitionReason: value['smartTransitionReason'] as String?,
        error: value['error'] as String?,
      );

  final String? trackId, title, artist, album;
  final String? playlistId;
  final int? playlistMemberId;
  final int queueRevision;
  final int? shuffleRevision;
  final ({int startMs, int endMs})? abLoop;
  final int? queueIndex;
  final LocalRepeatMode? repeat;
  final bool shuffle;
  final bool smartRadioSupported, smartRadio, smartRadioLoading;
  final String smartRadioStrategy;
  final List<({String id, String title, String artist})> upcoming;
  final int sleepTimerMinutes;
  final String? linkTrackId, linkSourceKey;
  final CloudResource? navidromeSong, remoteCover;
  final bool sourceMetadataReady;
  final String? sourceMimeType;
  final int? sourceSampleRateHz;
  final String? decoderName;
  final ({int? track, int? disc, int? year})? localTagNumbers;

  static CloudResource? _cloudResource(Object? value) {
    if (value is! Map) return null;
    final id = value['sourceId'];
    final key = value['key'];
    return id is String && key is String ? (sourceId: id, key: key) : null;
  }

  final bool hasArtwork;

  /// 电台和播客的网络封面地址；其他曲目为空。
  final String? artworkUrl;
  final bool playing, buffering, ended, hasNext, hasPrevious, exclusive;
  final LocalUpcomingTrack? shuffledNext;
  final int? shuffledNextIndex;
  final String? previousTitle, nextTitle;
  final Duration position, duration;
  final double speed;
  final bool nightcore, speedLocked;
  final LocalAudioOutput output;
  final String? usbDeviceKey;
  final LocalPcmDspState? dspState;
  final int? dspSampleRateHz, dspChannels;
  final double? dspReplayGainDb;
  final String? deviceName, audioRouteKey, audioRouteName, error;

  /// 当前出声设备的类别：`speaker`、`wired`、`bluetooth`、`usb`、`system`、`other`；
  /// 平台没有上报时为空。
  final String? audioRouteKind;
  final int? sampleRateHz, bitDepth, dsdRateHz;
  final LocalDsdMode? dsdMode;
  final LocalPcmUpsamplingReadout? pcmUpsampling;
  final LocalSmartTransitionStage smartTransitionStage;
  final String? smartTransitionReason;
}

/// Local playback by stable library IDs. The platform owns media and the queue.
abstract interface class LocalPlayback {
  static Future<void> retryCloudPlayback({
    required String trackId,
    required int index,
    required int revision,
  }) => _NativeLocalPlayback._methods.invokeMethod<void>('retryCloudPlayback', {
    'trackId': trackId,
    'index': index,
    'revision': revision,
  });

  /// iOS imports already live in a complete, ordered catalog. Android
  /// exchanges bounded windows with the Media3 service.
  static int? get localQueueLimit =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS ? null : 1000;

  static bool get supportsTta =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get supportsDsd =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static LocalPlayback? get device =>
      !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android || Platform.isIOS)
      ? _NativeLocalPlayback.instance
      : null;

  static Future<({String trackId, int index, Duration position})?> folderResume(
    String folderId,
  ) async {
    final row = await _NativeLocalPlayback._methods
        .invokeMapMethod<String, Object?>('folderResume', {
          'folderId': folderId,
        });
    if (row == null) return null;
    return (
      trackId: row['trackId'] as String,
      index: row['index'] as int,
      position: Duration(milliseconds: row['positionMs'] as int),
    );
  }

  Stream<LocalPlaybackSnapshot> get state;

  Future<void> play(
    String trackId, {
    required List<String> trackIds,
    int? startIndex,
    required Duration from,
    Map<String, Object?>? continuation,
  });
  Future<void> playMoment(String query, String bookmarkId);
  Future<void> playLinkTrack(LocalLinkTrack track, {required Duration from});
  Future<void> playLinkQueue(
    List<LocalLinkTrack> tracks, {
    Map<String, Object?>? continuation,
  });
  Future<void> playCloud(
    String sourceId,
    List<CloudEntry> tracks, {
    Map<String, Object?>? continuation,
    required int index,
    required Duration from,
  });

  /// Inserts a local library track right after the current item ([next]) or
  /// at the end of the queue. Starts a paused queue when nothing is loaded.
  Future<void> enqueue(String trackId, {required bool next});
  Future<void> playQueued(
    String trackId, {
    int? occurrence,
    required Duration from,
  });

  /// Supply [play] for UI actions so a late native update cannot invert them.
  Future<void> toggle({bool? play});
  Future<void> seek(Duration position);
  Future<void> setPlaybackSpeed(double speed, {required bool nightcore});
  Future<void> previous();
  Future<void> next();
  Future<void> setExclusive(bool enabled);

  /// Whether a new playback process claims the USB DAC again by itself.
  /// The output that is already running keeps its mode.
  Future<void> setUsbAutoRequest(bool enabled);

  /// Pause when headphones, Bluetooth or a DAC go away, and optionally pick
  /// playback up again when an external output returns after such a pause.
  Future<void> setAudioRoutePolicy({
    required bool pauseOnDisconnect,
    required bool resumeOnReconnect,
  });
  Future<void> setDsdMode(LocalDsdMode mode);
  Future<void> setPcmUpsampling(
    LocalPcmUpsamplingMode mode, {
    LocalPcmVoicing? voicing,
    LocalPcmReconstruction? reconstruction,
  });

  /// 0 cancels, -1 pauses at the current track boundary, and a positive
  /// value sets the native playback service deadline in minutes.
  Future<void> setSleepTimer(int minutes);

  /// Repeat and shuffle for the current and future queues.
  Future<void> setPlayMode({
    required LocalRepeatMode repeat,
    required bool shuffle,
    bool smartRadio = false,
  });

  /// Rule used by the native queue when shuffle is active.
  Future<void> setShuffleRule(
    LocalShuffleRule rule, {
    required int recentCount,
  });

  /// Allow local playback without taking audio focus from another app.
  Future<void> setMixWithOtherApps(bool enabled);

  /// Configure the Android service's track transitions and manual fades.
  Future<void> setTrackTransitions({
    required bool smartEnabled,
    required bool fadeEnabled,
    required int fadeDurationMs,
    required bool playPauseFadeEnabled,
    bool keepOutro = false,
  });

  /// Applies the current Android PCM effects settings together.
  Future<void> setPlaybackDsp({
    required bool equalizerEnabled,
    required List<double> gainsDb,
    List<PlaybackParametricBand> parametricBands = const [],
    required double preampDb,
    required PlaybackDspOptions options,
  });
  Future<void> requestUsbAccess();
}

/// Media3 repeat modes exposed to Flutter.
enum LocalRepeatMode { off, one, all }

enum PlaybackReplayGain { off, auto, track, album }

enum PlaybackCompressor { off, gentle, night }

enum PlaybackStereoEffect { off, crossfeed, hrtf }

/// Stable IDs from the Android sound-effect engine.
enum PlaybackSoundPreset {
  vocal('vocal'),
  bass('bass'),
  warm('warm'),
  wide('wide'),
  live('live'),
  hall('hall'),
  tape('tape'),
  night('night'),
  headphones('headphones'),
  echo('echo'),
  tube('tube'),
  vinyl('vinyl'),
  autoPan('autopan'),
  deEss('deess'),
  tremolo('tremolo'),
  phaser('phaser'),
  transient('transient'),
  flanger('flanger'),
  telephone('telephone'),
  digital('digital'),
  autoWah('autowah'),
  ringMod('ringmod');

  const PlaybackSoundPreset(this.id);

  final String id;

  static final _byId = {for (final preset in values) preset.id: preset};

  static PlaybackSoundPreset fromId(String id) => _byId[id] ?? vocal;
}

typedef PlaybackParametricBand = ({
  String type,
  double frequencyHz,
  double gainDb,
  double q,
});

typedef PlaybackDspOptions = ({
  bool bitPerfect,
  double balance,
  ({String model, String id})? headphoneProfile,
  String? headphoneConfiguration,
  String? portableEqualizer,
  PlaybackReplayGain replayGain,
  bool limiter,
  double limiterCeilingDb,
  PlaybackCompressor compressor,
  PlaybackStereoEffect stereoEffect,
  double crossfeedAmount,
  double hrtfAmount,
  PlaybackSoundPreset? soundPreset,
  PlaybackMsebValues? mseb,
  PlaybackChannelRouting? channelRouting,
  PlaybackLoudness? loudness,
});

final class _NativeLocalPlayback implements LocalPlayback {
  static final instance = _NativeLocalPlayback();
  static const _methods = MethodChannel('app.echo.platform/playback');
  static const _events = EventChannel('app.echo.platform/playback/state');

  @override
  late final Stream<LocalPlaybackSnapshot> state = _events
      .receiveBroadcastStream()
      .map(
        (event) =>
            LocalPlaybackSnapshot.fromMap(event as Map<Object?, Object?>),
      );
  @override
  Future<void> play(
    String trackId, {
    required List<String> trackIds,
    int? startIndex,
    required Duration from,
    Map<String, Object?>? continuation,
  }) => _methods.invokeMethod<void>('play', {
    'continuation': ?continuation,
    'trackId': trackId,
    'trackIds': trackIds,
    'startIndex': ?startIndex,
    'positionMs': from.inMilliseconds,
  });

  @override
  Future<void> playMoment(String query, String bookmarkId) => _methods
      .invokeMethod<void>('playMoment', {'query': query, 'id': bookmarkId});

  @override
  Future<void> playQueued(
    String trackId, {
    int? occurrence,
    required Duration from,
  }) => _methods.invokeMethod<void>('playQueued', {
    'trackId': trackId,
    'occurrence': ?occurrence,
    'positionMs': from.inMilliseconds,
  });

  @override
  Future<void> playCloud(
    String sourceId,
    List<CloudEntry> tracks, {
    Map<String, Object?>? continuation,
    required int index,
    required Duration from,
  }) => _methods.invokeMethod<void>('playCloud', {
    'continuation': ?continuation,
    'sourceId': sourceId,
    'tracks': [for (final track in tracks) track.playbackArguments],
    'index': index,
    'positionMs': from.inMilliseconds,
  });

  @override
  Future<void> playLinkTrack(LocalLinkTrack track, {required Duration from}) =>
      _methods.invokeMethod<void>('playLinkTrack', {
        ...track.playbackArguments,
        'positionMs': from.inMilliseconds,
      });

  @override
  Future<void> playLinkQueue(
    List<LocalLinkTrack> tracks, {
    Map<String, Object?>? continuation,
  }) => _methods.invokeMethod<void>('playLinkQueue', {
    'continuation': ?continuation,
    'tracks': [for (final track in tracks) track.playbackArguments],
  });

  @override
  Future<void> enqueue(String trackId, {required bool next}) => _methods
      .invokeMethod<void>('enqueue', {'trackId': trackId, 'next': next});

  @override
  Future<void> toggle({bool? play}) => _methods.invokeMethod<void>(
    'toggle',
    play == null ? null : {'play': play},
  );

  @override
  Future<void> seek(Duration position) => _methods.invokeMethod<void>('seek', {
    'positionMs': position.inMilliseconds,
  });

  @override
  Future<void> setPlaybackSpeed(double speed, {required bool nightcore}) =>
      _methods.invokeMethod<void>('setPlaybackSpeed', {
        'speed': speed,
        'nightcore': nightcore,
      });

  @override
  Future<void> previous() => _methods.invokeMethod<void>('previous');

  @override
  Future<void> next() => _methods.invokeMethod<void>('next');

  @override
  Future<void> setExclusive(bool enabled) =>
      _methods.invokeMethod<void>('setExclusive', {'enabled': enabled});

  @override
  Future<void> setUsbAutoRequest(bool enabled) =>
      _methods.invokeMethod<void>('setUsbAutoRequest', {'enabled': enabled});

  @override
  Future<void> setAudioRoutePolicy({
    required bool pauseOnDisconnect,
    required bool resumeOnReconnect,
  }) => _methods.invokeMethod<void>('setAudioRoutePolicy', {
    'pauseOnDisconnect': pauseOnDisconnect,
    'resumeOnReconnect': resumeOnReconnect,
  });

  @override
  Future<void> setDsdMode(LocalDsdMode mode) =>
      _methods.invokeMethod<void>('setDsdMode', {'mode': mode.name});

  @override
  Future<void> setPcmUpsampling(
    LocalPcmUpsamplingMode mode, {
    LocalPcmVoicing? voicing,
    LocalPcmReconstruction? reconstruction,
  }) => _methods.invokeMethod<void>('setPcmUpsampling', {
    'mode': mode.name,
    if (voicing != null) 'voicing': voicing.name,
    if (reconstruction != null) 'reconstruction': reconstruction.name,
  });

  @override
  Future<void> setSleepTimer(int minutes) =>
      _methods.invokeMethod<void>('setSleepTimer', {'minutes': minutes});

  @override
  Future<void> setPlayMode({
    required LocalRepeatMode repeat,
    required bool shuffle,
    bool smartRadio = false,
  }) => _methods.invokeMethod<void>('setPlayMode', {
    'repeat': repeat.name,
    'shuffle': shuffle,
    if (smartRadio) 'smartRadio': true,
  });

  @override
  Future<void> setShuffleRule(
    LocalShuffleRule rule, {
    required int recentCount,
  }) => _methods.invokeMethod<void>('setShuffleRule', {
    'rule': rule.name,
    'recentCount': recentCount,
  });

  @override
  Future<void> setMixWithOtherApps(bool enabled) =>
      _methods.invokeMethod<void>('setMixWithOtherApps', {'enabled': enabled});

  @override
  Future<void> setTrackTransitions({
    required bool smartEnabled,
    required bool fadeEnabled,
    required int fadeDurationMs,
    required bool playPauseFadeEnabled,
    bool keepOutro = false,
  }) => _methods.invokeMethod<void>('setTrackTransitions', {
    'smartEnabled': smartEnabled,
    'fadeEnabled': fadeEnabled,
    'fadeDurationMs': fadeDurationMs,
    'playPauseFadeEnabled': playPauseFadeEnabled,
    if (keepOutro) 'keepOutro': true,
  });

  @override
  Future<void> setPlaybackDsp({
    required bool equalizerEnabled,
    required List<double> gainsDb,
    List<PlaybackParametricBand> parametricBands = const [],
    required double preampDb,
    required PlaybackDspOptions options,
  }) => _methods.invokeMethod<void>('setPlaybackDsp', {
    'enabled': equalizerEnabled,
    'gainsDb': gainsDb,
    if (parametricBands.isNotEmpty)
      'parametricBands': [
        for (final band in parametricBands)
          {
            'type': band.type,
            'frequencyHz': band.frequencyHz,
            'gainDb': band.gainDb,
            'q': band.q,
          },
      ],
    'preampDb': preampDb,
    'bitPerfect': options.bitPerfect,
    'balance': options.balance,
    'headphoneModel': options.headphoneProfile?.model,
    'headphoneProfile': options.headphoneProfile?.id,
    'headphoneConfiguration': ?options.headphoneConfiguration,
    'portableEqualizer': ?options.portableEqualizer,
    'replayGain': options.replayGain.name,
    'limiter': options.limiter,
    'limiterCeilingDb': options.limiterCeilingDb,
    'compressor': options.compressor.name,
    'stereoEffect': options.stereoEffect.name,
    'crossfeedAmount': options.crossfeedAmount,
    'hrtfAmount': options.hrtfAmount,
    if (options.soundPreset case final preset?) 'soundPreset': preset.id,
    if (options.mseb case final mseb?) 'mseb': mseb.values,
    if (options.channelRouting case final routing?)
      'channelRouting': {
        'enabled': routing.enabled,
        'mode': routing.mode.name,
        'swap': routing.swap,
        'constantPower': routing.constantPower,
        'left': _calibrationMap(routing.left),
        'right': _calibrationMap(routing.right),
      },
    if (options.loudness case final loudness?)
      'loudness': {
        'volumeDb': loudness.volumeDb,
        'replayGainPreampDb': loudness.replayGainPreampDb,
        if (loudness.compensation case final compensation?)
          'compensation': {
            'referenceDb': compensation.referenceDb,
            'bassDb': compensation.bassDb,
            'trebleDb': compensation.trebleDb,
          },
      },
  });

  static Map<String, Object> _calibrationMap(PlaybackChannelCalibration side) {
    final (low, mid, high) = side.toneDb;
    return {
      'gainDb': side.gainDb,
      'invert': side.invert,
      'delayMs': side.delayMs,
      'toneDb': [low, mid, high],
    };
  }

  @override
  Future<void> requestUsbAccess() =>
      _methods.invokeMethod<void>('requestUsbAccess');
}
