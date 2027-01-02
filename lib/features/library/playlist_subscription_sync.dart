import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'device_playlist_actions.dart' show localCollectionChanges;
import 'subscription_feeds.dart';

class SubscriptionSnapshot {
  const SubscriptionSnapshot(this.songs, this.complete);
  final List<FeedSong> songs;
  final bool complete;

  /// A truncated or shifting feed can add songs but cannot authorize deletion.
  /// Providers without a revision are checked against a second read on changes.
  static Future<SubscriptionSnapshot> read(
    Future<FeedPage> Function(int) fetch,
    bool Function() current, {
    void Function(int, int?)? progress,
    bool verify = false,
  }) async {
    final songs = <FeedSong>[];
    int cursor = 0;
    String? revision;
    int? total;
    bool full = false, truncated = false;
    for (var page = 0; page < 1000 && current(); page++) {
      FeedPage data;
      try {
        data = await fetch(cursor);
      } on Exception {
        if (songs.isEmpty) rethrow;
        break;
      }
      if (!current()) break;
      if (page == 0) {
        total = data.total;
        revision = data.revision;
      }
      if (data.revision != revision ||
          data.total != total ||
          (total != null && total < 0)) {
        break;
      }
      final space = 10000 - songs.length;
      songs.addAll(data.songs.take(space));
      progress?.call(songs.length, total);
      // Keep reading known pages from older PCs, but never use an incomplete
      // result to remove a local entry, even when a later page looks complete.
      truncated = truncated || data.truncated;
      if (data.songs.length > space) break;
      final next = data.next;
      if (next == null) {
        full = !truncated && (total == null || songs.length == total);
        break;
      }
      if (next <= cursor || data.songs.isEmpty || songs.length >= 10000) break;
      cursor = next;
    }
    if (!current()) return const SubscriptionSnapshot([], false);
    if (full && verify && revision == null) {
      try {
        final again = await read(fetch, current);
        full = again.complete && listEquals(again.songs, songs);
      } on Exception {
        full = false;
      }
    }
    return SubscriptionSnapshot(songs, full && current());
  }
}

class PlaylistSubscriptionSync extends ChangeNotifier {
  PlaylistSubscriptionSync(
    this.feeds, {
    this.store = const LocalSubscriptions(),
  });
  final SubscriptionFeeds feeds;
  final LocalSubscriptions store;
  static const interval = Duration(hours: 6);
  static const retry = Duration(minutes: 15);
  Timer? _tick, _delayed;
  bool _foreground = false, _disposed = false;
  Object? _device;
  Completer<void>? _stop;
  int? active;
  int loaded = 0;
  int? total;
  String? target;
  bool get running => _stop != null;
  bool get cancelled => _stop?.isCompleted == true;

  void start(bool foreground) {
    feeds.remote.addListener(_connection);
    setForeground(foreground);
  }

  void _connection() {
    final key = feeds.remote.connectedDevice?.id;
    if (key == _device) return;
    _device = key;
    if (key != null && _foreground) _soon();
  }

  void _soon() {
    _delayed?.cancel();
    _delayed = Timer(const Duration(seconds: 4), () => sync(automatic: true));
  }

  void setForeground(bool value) {
    if (value == _foreground || _disposed) return;
    _foreground = value;
    _tick?.cancel();
    _delayed?.cancel();
    if (value) {
      _soon();
      _tick = Timer.periodic(retry, (_) => sync(automatic: true));
    } else {
      cancel();
    }
  }

  void cancel() {
    if (running && !cancelled) _stop!.complete();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    feeds.remote.removeListener(_connection);
    cancel();
    _tick?.cancel();
    _delayed?.cancel();
    super.dispose();
  }

  static bool due(PlaylistSubscription source, int now) {
    if (!source.automatic) return false;
    final wait = source.status == 'unavailable' || source.status == 'partial'
        ? retry
        : interval;
    return source.lastRun == 0 ||
        now < source.lastRun ||
        now - source.lastRun >= wait.inMilliseconds;
  }

  Future<void> sync({
    String? playlistId,
    int? key,
    bool automatic = false,
  }) async {
    if (_disposed || running || automatic && !_foreground) return;
    final abort = Completer<void>();
    _stop = abort;
    bool live() => !abort.isCompleted && !_disposed;
    _notify();
    try {
      final jobs = await store.list(playlistId);
      for (final job in jobs) {
        if (!live()) break;
        if (key != null && key != job.key ||
            automatic && !due(job, DateTime.now().millisecondsSinceEpoch)) {
          continue;
        }
        final source = job.source;
        if (automatic && feeds.identity(source) == null) continue;
        final current = (await store.list(job.playlistId))
            .where((item) => item.key == job.key && item.version == job.version)
            .firstOrNull;
        if (current == null || !live()) continue;
        active = current.key;
        target = current.playlistId;
        loaded = 0;
        total = null;
        _notify();
        try {
          await _one(current, abort);
        } on Exception {
          if (live()) {
            try {
              await store.failure(current);
            } on Exception {
              /* detached or changed */
            }
          }
        }
      }
    } on Exception {
      if (!automatic) rethrow;
    } finally {
      if (!abort.isCompleted) abort.complete();
      _stop = null;
      active = null;
      target = null;
      _notify();
    }
  }

  Future<void> _one(PlaylistSubscription sub, Completer<void> abort) async {
    final source = sub.source;
    final identity = feeds.identity(source);
    if (identity == null) throw const FormatException('Source unavailable');
    bool current() =>
        !abort.isCompleted && !_disposed && identity == feeds.identity(source);
    final snapshot = await SubscriptionSnapshot.read(
      (cursor) => feeds
          .read(source, cursor, abort: abort.future)
          .timeout(const Duration(seconds: 25)),
      current,
      verify: sub.lastRun != 0,
      progress: (count, size) {
        loaded = count;
        total = size;
        _notify();
      },
    );
    if (!current()) return;
    final matched = <String>{};
    int missed = 0;
    if (source.kind == SubscriptionKind.folder) {
      matched.addAll(snapshot.songs.map((e) => e.id));
    } else {
      for (int start = 0; start < snapshot.songs.length; start += 100) {
        if (!current()) return;
        final rows = snapshot.songs.skip(start).take(100);
        final ids = await store.match([
          for (final t in rows)
            {
              'title': t.title,
              'artist': t.artist,
              'album': ?t.album,
              'durationMs': t.durationMs,
            },
        ]);
        if (ids.length != rows.length) {
          throw const FormatException('Incomplete match response');
        }
        matched.addAll(ids.nonNulls);
        missed += ids.where((id) => id == null).length;
      }
    }
    if (!current()) return;
    // Empty unversioned results may mean a revoked folder grant, a plugin
    // outage or a missing PC playlist. Never erase a playlist on that signal.
    final complete =
        snapshot.complete &&
        (snapshot.songs.isNotEmpty ||
            source.kind == SubscriptionKind.navidrome);
    final fresh = await store.apply(
      sub,
      matched.toList(),
      missed: missed,
      complete: complete,
    );
    final report = fresh.where((r) => r.key == sub.key).firstOrNull;
    if (report != null && (report.added > 0 || report.removed > 0)) {
      localCollectionChanges.value++;
    }
  }
}

class SubscriptionScope extends InheritedWidget {
  const SubscriptionScope({
    super.key,
    required this.sync,
    required super.child,
  });
  final PlaylistSubscriptionSync? sync;
  @override
  bool updateShouldNotify(SubscriptionScope oldWidget) =>
      sync != oldWidget.sync;
}
