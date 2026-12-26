import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';

typedef _Json = Map<String, dynamic>;

/// Collection snapshots use portable metadata. Require one PC catalogue result
/// before asking the existing transfer route for the original file.
Future<({List<LinkCatalogEntry> tracks, int unresolved})>
planCollectionDownload({
  required CompanionSession session,
  required List<Map<String, dynamic>> desired,
  required Future<void> cancel,
  required bool Function() isCurrent,
}) async {
  String normalize(Object? value) =>
      (value as String? ?? '').trim().toLowerCase();
  final distinct = {
    for (final track in desired)
      (
        normalize(track['title']),
        normalize(track['artist']),
        normalize(track['album']),
        track['durationMs'],
      ): track,
  }.values.toList(growable: false);
  final missing = <_Json>[];
  for (var start = 0; start < distinct.length && isCurrent(); start += 200) {
    final batch = distinct.skip(start).take(200).toList();
    final result = await const EchoLocalSync().call('missingTracks', {
      'tracks': batch,
    });
    missing.addAll(
      (result['indices'] as List).cast<int>().map((i) => batch[i]),
    );
  }

  Future<LinkCatalogEntry?> find(_Json track) async {
    final title = track['title'] as String;
    final duration = track['durationMs'] as int;
    final album = normalize(track['album']);
    LinkCatalogEntry? found;
    for (var page = 1; page <= 4 && isCurrent(); page++) {
      final results = await session.catalog.browse(
        query: title,
        page: page,
        abort: cancel,
      );
      for (final row in results.entries) {
        if (!row.canPlay ||
            !row.canDownload ||
            normalize(row.title) != normalize(title) ||
            normalize(row.metadata['artist']) != normalize(track['artist']) ||
            (album.isNotEmpty && normalize(row.metadata['album']) != album) ||
            ((row.metadata['durationMs'] as int? ?? 0) - duration).abs() >
                2000) {
          continue;
        }
        if (found != null && found.id != row.id) return null;
        found = row;
      }
      if (!results.hasNext) return found;
    }
    return null;
  }

  final tracks = <String, LinkCatalogEntry>{};
  var unresolved = 0;
  for (var start = 0; start < missing.length && isCurrent(); start += 4) {
    final results = await Future.wait(missing.skip(start).take(4).map(find));
    for (final track in results) {
      if (track == null) {
        unresolved++;
      } else {
        tracks[track.id] = track;
      }
    }
  }
  return (
    tracks: tracks.values.toList(growable: false),
    unresolved: unresolved,
  );
}

/// The new MediaStore entries may have arrived after the current scan took its snapshot.
/// Subscribe before starting, then check the active ID again if the native side was busy.
Future<void> indexCollectionDownloads(
  LocalMusicLibrary library, {
  bool waitForCompletion = true,
}) async {
  if (!await library.hasAudioAccess() && !await library.requestAudioAccess()) {
    return;
  }
  final finished = <String>{};
  Completer<void>? completed;
  String? waitingFor;
  final subscription = library.scanProgress.listen(
    (scan) {
      if (!scan.isFinished || scan.id == null) return;
      finished.add(scan.id!);
      final signal = completed;
      if (scan.id == waitingFor && signal != null && !signal.isCompleted) {
        signal.complete();
      }
    },
    onError: (Object error, StackTrace stack) {
      final signal = completed;
      if (signal != null && !signal.isCompleted) {
        signal.completeError(error, stack);
      }
    },
  );
  Future<void> waitForScan(LocalScanSnapshot scan) async {
    final id = scan.id;
    if (scan.isFinished || id == null || finished.contains(id)) return;
    final signal = completed = Completer<void>();
    waitingFor = id;
    try {
      await signal.future.timeout(const Duration(minutes: 3));
    } finally {
      completed = null;
      waitingFor = null;
    }
  }

  try {
    LocalScanSnapshot started;
    try {
      started = await library.startScan();
    } on PlatformException catch (error) {
      if (error.code != 'scanBusy') rethrow;
      final active = await library.latestScan();
      if (active.isScanning) await waitForScan(active);
      started = await library.startScan();
    }
    if (waitForCompletion) await waitForScan(started);
  } finally {
    // This is a shared broadcast. Detach our listener without waiting for
    // platform channel cleanup, which belongs to the library.
    unawaited(subscription.cancel());
  }
}
