import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../player/player_controller.dart';
import 'pc_stream_track.dart' show grantPcTrack;

String linkPlaybackSourceKey(CompanionSession session, LinkDevice device) =>
    device.id?.isNotEmpty == true
    ? 'device:${device.id}'
    : 'origin:${session.target.origin}';

bool canContinuePcTrack(RemotePlayback state) =>
    state.trackId?.isNotEmpty == true &&
    state.state != 'stopped' &&
    (state.playbackId != null || state.currentQueueId != null);

Future<RemotePlayback> continueOnPhone(
  CompanionSession session,
  PlayerController phone,
  bool Function() isCurrent,
) async {
  final first = await session.read();
  if (!isCurrent()) return first;
  if (!canContinuePcTrack(first)) {
    throw const LinkException(
      'No track to resume',
      code: 'mobileNoTrackToResume',
    );
  }
  final sourceKey = linkPlaybackSourceKey(session, session.currentDevice!);
  final trackId = first.trackId!;
  final stream = await session.catalog.phoneStream(
    trackId,
    sourceRange: true,
    acceptDsd: LocalPlayback.supportsDsd,
    acceptTta: LocalPlayback.supportsTta,
  );
  if (!isCurrent()) return first;
  final latest = await session.read();
  if (!isCurrent()) return latest;
  if (!_samePlayback(first, latest) ||
      sourceKey != linkPlaybackSourceKey(session, session.currentDevice!)) {
    throw const LinkException(
      'The computer switched tracks',
      code: 'mobileTrackChanged',
    );
  }
  if (stream.expiresAt case final expiry?
      when !expiry.isAfter(DateTime.now())) {
    throw const LinkException(
      'The stream grant expired',
      code: 'mobileStreamExpired',
    );
  }
  final range = stream.sourceRange;
  final duration = latest.durationMs > 0
      ? latest.durationMs
      : (stream.track['durationMs'] as num?)?.round() ?? 0;
  await phone.playLinkTrack(
    LocalLinkTrack(
      sourceKey: sourceKey,
      trackId: trackId,
      url: stream.url,
      title: stream.track['title'] as String? ?? latest.title,
      artist: stream.track['artist'] as String? ?? latest.artist,
      album: stream.track['album'] as String?,
      duration: Duration(milliseconds: duration),
      clipStart: range?.start ?? Duration.zero,
      clipEnd: range?.end,
    ),
    from: Duration(milliseconds: _resumePosition(latest.positionMs, duration)),
  );
  return latest;
}

Future<RemotePlayback> continueOnPc(
  CompanionSession session,
  PlayerController phone,
  bool Function() isCurrent,
) async {
  final current = await session.read();
  if (!isCurrent()) return current;
  final state = phone.nativeState;
  final id = state.linkTrackId;
  if (id == null ||
      state.linkSourceKey !=
          linkPlaybackSourceKey(session, session.currentDevice!)) {
    throw const LinkException(
      'The phone track belongs to another source',
      code: 'mobileTrackFromAnotherSource',
    );
  }
  return session.handoffToPc(
    id,
    _resumePosition(
      phone.position.inMilliseconds,
      phone.duration.inMilliseconds,
    ),
  );
}

const _windowSize = 16;
const _queueChanged = LinkException(
  'The source queue changed',
  code: 'mobileTrackChanged',
);

/// Preserves positions and duplicate entries. The grants are fetched per track ID.
Future<RemotePlayback> handoffQueueToPhone(
  CompanionSession session,
  PlayerController phone,
  bool Function() isCurrent,
) async {
  final source = await session.read();
  if (!isCurrent()) return source;
  if (!canContinuePcTrack(source) || source.currentQueueId == null) {
    return continueOnPhone(session, phone, isCurrent);
  }
  final phoneBefore = phone.nativeState.queueRevision;
  final device = session.currentDevice!;
  final window = await _pcWindow(session, source);
  if (!isCurrent()) return source;
  final byId = <String, LocalLinkTrack>{};
  for (var offset = 0; offset < window.length; offset += 4) {
    if (!isCurrent()) return source;
    await Future.wait(
      window.skip(offset).take(4).map((entry) async {
        final track = await grantPcTrack(session, device, entry);
        byId[entry.id] = track;
      }),
    );
  }
  final latest = await session.read();
  if (!isCurrent()) return latest;
  if (!_samePlayback(source, latest) ||
      source.queueRevision != latest.queueRevision ||
      phone.nativeState.queueRevision != phoneBefore) {
    throw _queueChanged;
  }
  final tracks = [for (final row in window) byId[row.id]!];
  await const LocalPlaybackQueue().playLinkHandoff(
    tracks,
    positionMs: _resumePosition(latest.positionMs, latest.durationMs),
    playing: latest.playing,
    order: latest.playbackOrder ?? 'sequential',
    rate: latest.playbackRate,
  );
  await _waitForPhone(
    phone,
    isCurrent,
    matches: (state) =>
        state.queueRevision != phoneBefore &&
        state.queueIndex == 0 &&
        state.linkTrackId == tracks.first.trackId &&
        state.linkSourceKey == tracks.first.sourceKey &&
        !state.buffering &&
        (!latest.playing || state.playing),
  );
  if (!isCurrent() ||
      !latest.playing ||
      latest.playbackId == null ||
      device.capabilities['guardedHandoffPause'] != true) {
    return latest;
  }
  try {
    return await session.pauseHandoff(latest.playbackId!);
  } on LinkException catch (error) {
    if (error.status == 409) return session.read();
    rethrow;
  }
}

Future<List<LinkCatalogEntry>> _pcWindow(
  CompanionSession session,
  RemotePlayback source,
) async {
  final first = await session.queue();
  final occurrence = source.currentQueueId!;
  final ordinal = int.tryParse(occurrence.split(':').last);
  if (source.queueRevision != null && first.revision != source.queueRevision ||
      first.currentOccurrenceId != occurrence ||
      ordinal == null ||
      ordinal <= 0 ||
      first.pageSize <= 0) {
    throw _queueChanged;
  }
  final startPage = (ordinal - 1) ~/ first.pageSize + 1;
  final rows = <LinkQueueItem>[];
  for (var p = startPage; rows.length < _windowSize; p++) {
    final page = p == first.page ? first : await session.queue(page: p);
    if (page.revision != first.revision ||
        page.currentOccurrenceId != occurrence ||
        page.page != p ||
        page.pageSize != first.pageSize) {
      throw _queueChanged;
    }
    if (p == startPage) {
      final index = page.items.indexWhere(
        (item) => item.occurrenceId == occurrence,
      );
      if (index < 0 || page.items[index].trackId != source.trackId) {
        throw _queueChanged;
      }
      rows.addAll(page.items.skip(index));
    } else {
      rows.addAll(page.items);
    }
    if (page.page * page.pageSize >= page.total || page.items.isEmpty) break;
  }
  return [
    for (final item in rows.take(_windowSize))
      LinkCatalogEntry.fromJson({
        'id': item.trackId,
        'title': item.title,
        'subtitle': item.artist,
        'kind': 'track',
        'canPlay': true,
      }),
  ];
}

Future<void> _waitForPhone(
  PlayerController phone,
  bool Function() isCurrent, {
  required bool Function(LocalPlaybackSnapshot) matches,
}) async {
  final ready = Completer<void>();
  void update() {
    if (ready.isCompleted) return;
    if (!isCurrent() || matches(phone.nativeState)) ready.complete();
  }

  phone.addListener(update);
  update();
  try {
    await ready.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        if (!isCurrent()) return;
        throw const LinkException(
          'The target did not start playing',
          code: 'mobileHandoffNotReady',
        );
      },
    );
  } finally {
    phone.removeListener(update);
  }
}

/// The first reverse handoff supports tracks streamed from this same computer.
Future<RemotePlayback> handoffQueueToPc(
  CompanionSession session,
  PlayerController phone,
  bool Function() isCurrent,
) async {
  final target = await session.read();
  if (!isCurrent()) return target;
  final current = phone.nativeState;
  final source = linkPlaybackSourceKey(session, session.currentDevice!);
  final index = current.queueIndex;
  final id = current.trackId;
  if (current.linkSourceKey != source ||
      index == null ||
      id == null ||
      current.linkTrackId == null) {
    throw const LinkException(
      'The phone track belongs to another source',
      code: 'mobileTrackFromAnotherSource',
    );
  }
  if (!current.playing) return continueOnPc(session, phone, isCurrent);
  final ids = await const LocalPlaybackQueue().linkHandoffWindow(
    revision: current.queueRevision,
    index: index,
    source: source,
  );
  if (!isCurrent()) return target;
  final now = phone.nativeState;
  if (ids.isEmpty ||
      ids.first != current.linkTrackId ||
      now.queueRevision != current.queueRevision ||
      now.queueIndex != index ||
      now.trackId != id ||
      !now.playing) {
    throw _queueChanged;
  }
  var response = await session.replaceQueue(
    ids,
    positionMs: _resumePosition(
      phone.position.inMilliseconds,
      phone.duration.inMilliseconds,
    ),
  );
  if (!isCurrent()) return response;
  int? confirmedRevision;
  String? confirmedOccurrence;
  for (var i = 0; i <= 16; i++) {
    if (!isCurrent()) return response;
    final revision = response.queueRevision;
    final occurrence = response.currentQueueId;
    final installed =
        revision != null &&
        revision != target.queueRevision &&
        occurrence != null &&
        response.trackId == ids.first;
    if (confirmedRevision != null &&
        (!installed ||
            revision != confirmedRevision ||
            occurrence != confirmedOccurrence)) {
      throw _queueChanged;
    }
    if (installed) {
      confirmedRevision = revision;
      confirmedOccurrence = occurrence;
      if (response.playing) break;
    }
    if (i == 16) break;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!isCurrent()) return response;
    response = await session.read();
  }
  if (!response.playing ||
      response.trackId != ids.first ||
      confirmedRevision == null) {
    throw const LinkException(
      'The target did not start playing',
      code: 'mobileHandoffNotReady',
    );
  }
  if (!isCurrent()) return response;
  await const LocalPlaybackQueue().pauseHandoff(
    revision: current.queueRevision,
    index: index,
    trackId: id,
  );
  final device = session.currentDevice!;
  if (!isCurrent()) return response;
  if (device.supportsPlaybackAction('setPlaybackOrder')) {
    final mode = switch ((current.shuffle, current.repeat)) {
      (true, LocalRepeatMode.one) => LinkPlaybackOrder.shuffleRepeatOne,
      (true, LocalRepeatMode.all) => LinkPlaybackOrder.shuffleRepeatAll,
      (true, _) => LinkPlaybackOrder.shuffle,
      (false, LocalRepeatMode.one) => LinkPlaybackOrder.repeatOne,
      (false, LocalRepeatMode.all) => LinkPlaybackOrder.repeatAll,
      _ => LinkPlaybackOrder.sequential,
    };
    response = await session.setPlaybackOrder(mode);
  }
  if (isCurrent() && device.supportsPlaybackAction('setPlaybackRate')) {
    response = await session.setPlaybackRate(current.speed.clamp(.5, 2.0));
  }
  return response;
}

bool _samePlayback(RemotePlayback expected, RemotePlayback actual) =>
    canContinuePcTrack(actual) &&
    expected.trackId == actual.trackId &&
    (expected.playbackId != null
        ? expected.playbackId == actual.playbackId
        : expected.currentQueueId == actual.currentQueueId);

int _resumePosition(int position, int duration) => duration > 0
    ? position.clamp(0, duration - 1)
    : (position < 0 ? 0 : position);
