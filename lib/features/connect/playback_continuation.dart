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
  final position = _resumePosition(
    phone.position.inMilliseconds,
    phone.duration.inMilliseconds,
  );
  if (session.currentDevice?.capabilities['guardedQueueHandoff'] == true) {
    return session.replaceQueue(
      [id],
      positionMs: position,
      handoffFrom: current,
    );
  }
  return session.handoffToPc(id, position);
}

const _queueChanged = LinkException(
  'The source queue changed',
  code: 'mobileTrackChanged',
);

/// Install the current selection first, then continue the same queue in pages.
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
  final occurrence = source.currentQueueId!;
  final ordinal = int.tryParse(occurrence.split(':').last);
  final first = await session.queue();
  if (!isCurrent()) return source;
  if (first.pageSize <= 0 ||
      ordinal == null ||
      ordinal < 1 ||
      ordinal > first.total ||
      first.currentOccurrenceId != occurrence ||
      source.queueRevision != null && source.queueRevision != first.revision) {
    throw _queueChanged;
  }
  final pageNumber = (ordinal - 1) ~/ first.pageSize + 1;
  final page = pageNumber == first.page
      ? first
      : await session.queue(page: pageNumber);
  if (!isCurrent()) return source;
  final start = (ordinal - 1) % first.pageSize;
  final row = page.items.elementAtOrNull(start);
  if (page.page != pageNumber ||
      page.pageSize != first.pageSize ||
      page.currentOccurrenceId != occurrence ||
      page.revision != first.revision ||
      row == null ||
      row.occurrenceId != occurrence ||
      row.trackId != source.trackId) {
    throw _queueChanged;
  }
  // Only the selected item must be playable before the phone can take over.
  final initial = await grantPcTrack(session, device, _entry(row));
  if (!isCurrent()) return source;
  final cursor = <String, Object?>{
    'kind': 'handoff',
    'sourceKey': initial.sourceKey,
    'zone': device.activeZone,
    'revision': first.revision,
    'prefix': occurrence.split(':').first,
    'pageSize': first.pageSize,
    'total': first.total,
    'offset': ordinal,
  };

  final latest = await session.read();
  if (!isCurrent()) return latest;
  if (!_samePlayback(source, latest) ||
      source.queueRevision != latest.queueRevision ||
      phone.nativeState.queueRevision != phoneBefore) {
    throw _queueChanged;
  }
  await const LocalPlaybackQueue().playLinkHandoff(
    [initial],
    sourceQueueId: occurrence,
    continuation: ordinal < first.total ? cursor : null,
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
        state.linkTrackId == initial.trackId &&
        state.linkSourceKey == initial.sourceKey &&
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

LinkCatalogEntry _entry(LinkQueueItem item) => LinkCatalogEntry.fromJson({
  'id': item.trackId,
  'title': item.title,
  'subtitle': item.artist,
  'kind': 'track',
  'canPlay': true,
});

/// Called by the native playback queue near its end, even after closing the
/// device page. Never append items from a later revision or a different zone.
Future<Map<String, Object?>> loadHandoffPage(
  CompanionSession session,
  Map<Object?, Object?> cursor,
  bool Function() current, {
  void Function()? onPartial,
}) async {
  final device = session.currentDevice;
  final pageSize = cursor['pageSize'] as int;
  final total = cursor['total'] as int;
  var offset = cursor['offset'] as int;
  if (device == null || pageSize <= 0 || offset < 0 || offset >= total) {
    throw _queueChanged;
  }
  void check() {
    final active = session.currentDevice;
    if (!current() ||
        active == null ||
        active.activeZone != cursor['zone'] ||
        linkPlaybackSourceKey(session, active) != cursor['sourceKey']) {
      throw _queueChanged;
    }
  }

  final tracks = <Map<String, Object?>>[];
  var skipped = false;
  final grants = <String, Future<LocalLinkTrack?>>{};
  Future<LocalLinkTrack?> grant(LinkQueueItem item) async {
    // Only positive local catalogue IDs support stream grants. Other sources
    // remain in the computer's original queue, including duplicate entries.
    if ((int.tryParse(item.trackId) ?? 0) <= 0) return null;
    try {
      return await grantPcTrack(session, device, _entry(item));
    } on LinkException catch (error) {
      if (const [400, 404, 415, 422].contains(error.status)) return null;
      rethrow;
    }
  }

  while (offset < total && tracks.isEmpty) {
    check();
    final pageNumber = offset ~/ pageSize + 1;
    final page = await session.queue(page: pageNumber);
    check();
    if (page.revision != cursor['revision'] ||
        page.page != pageNumber ||
        page.pageSize != pageSize ||
        page.total != total ||
        page.items.length !=
            (total - (pageNumber - 1) * pageSize).clamp(0, pageSize)) {
      throw _queueChanged;
    }
    var index = offset % pageSize;
    while (index < page.items.length && tracks.length < 12) {
      final count = (12 - tracks.length).clamp(1, 4);
      final rows = page.items.skip(index).take(count).toList();
      if (rows.any(
        (row) => row.occurrenceId != '${cursor['prefix']}:${row.index + 1}',
      )) {
        throw _queueChanged;
      }
      final batch = await Future.wait([
        for (final row in rows)
          grants.putIfAbsent(row.trackId, () => grant(row)),
      ]);
      check();
      for (final (i, track) in batch.indexed) {
        if (track == null) {
          skipped = true;
          continue;
        }
        tracks.add({
          ...track.playbackArguments,
          'sourceQueueId': rows[i].occurrenceId,
        });
      }
      index += rows.length;
      offset += rows.length;
    }
  }
  if (skipped && cursor['notified'] != true) onPartial?.call();
  return {
    'tracks': tracks,
    if (offset < total)
      'continuation': {
        ...cursor.cast<String, Object?>(),
        'offset': offset,
        if (skipped) 'notified': true,
      },
  };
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
  bool Function() isCurrent, {
  void Function()? onPartial,
}) async {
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
  // The user explicitly asked to resume on PC, even if the phone is paused.
  final guarded =
      session.currentDevice?.capabilities['guardedQueueHandoff'] == true;
  final window = await const LocalPlaybackQueue().linkHandoffWindow(
    revision: current.queueRevision,
    index: index,
    source: source,
  );
  if (!isCurrent()) return target;
  final now = phone.nativeState;
  if (window.ids.elementAtOrNull(window.startIndex) != current.linkTrackId ||
      now.queueRevision != current.queueRevision ||
      now.queueIndex != index ||
      now.trackId != id ||
      now.playing != current.playing) {
    throw _queueChanged;
  }
  final position = _resumePosition(
    phone.position.inMilliseconds,
    phone.duration.inMilliseconds,
  );
  final original = guarded ? window.sourceQueueId : null;
  if (original != null &&
      original.split(':').first !=
          "${target.epoch?.replaceAll('-', '')}.${target.queueRevision}") {
    throw _queueChanged;
  }
  var response = original != null
      ? await session.resumeQueueItem(original, target, position)
      : await session.replaceQueue(
          window.ids,
          startIndex: window.startIndex,
          handoffFrom: target,
          positionMs: position,
        );
  if (!isCurrent()) return response;
  final selectedPlaybackId = response.playbackId;
  int? confirmedRevision;
  String? confirmedOccurrence;
  for (var i = 0; i <= 16; i++) {
    if (!isCurrent()) return response;
    if (guarded &&
        (response.epoch != target.epoch ||
            response.playbackId != selectedPlaybackId)) {
      throw _queueChanged;
    }
    final revision = response.queueRevision;
    final occurrence = response.currentQueueId;
    final installed =
        revision != null &&
        (original == null
            ? revision != target.queueRevision
            : occurrence == original) &&
        occurrence != null &&
        response.trackId == current.linkTrackId;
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
      response.trackId != current.linkTrackId ||
      confirmedRevision == null) {
    throw const LinkException(
      'The target did not start playing',
      code: 'mobileHandoffNotReady',
    );
  }
  if (!isCurrent()) return response;
  if (original == null && window.partial) onPartial?.call();
  final latest = phone.nativeState;
  if (latest.queueRevision != current.queueRevision ||
      latest.queueIndex != index ||
      latest.trackId != id ||
      latest.playing != current.playing) {
    throw _queueChanged;
  }
  if (current.playing) {
    await const LocalPlaybackQueue().pauseHandoff(
      revision: current.queueRevision,
      index: index,
      trackId: id,
    );
  }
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
  if (guarded && response.playbackId != selectedPlaybackId) throw _queueChanged;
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
