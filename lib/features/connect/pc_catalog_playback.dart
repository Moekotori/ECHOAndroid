import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../player/player_controller.dart';
import 'pc_stream_track.dart';
import 'playback_continuation.dart';

/// One immutable browse scope shared by the full catalog and search results.
class PcCatalogPlayback {
  const PcCatalogPlayback({
    required this.kind,
    required this.query,
    this.sort,
    this.filters,
    this.parentKind,
    this.parentId,
  });

  final LinkCatalogKind kind;
  final String query;
  final String? sort, parentId, filters;
  final LinkCatalogParent? parentKind;

  Future<LinkCatalogPage> _read(
    CompanionSession session,
    int page, {
    Future<void>? abort,
  }) async {
    final result = await session.catalog.browse(
      kind: kind,
      query: query,
      filters: filters,
      sort: sort,
      parentKind: parentKind,
      parentId: parentId,
      page: page,
      abort: abort,
    );
    if (result.page != page || result.pageSize <= 0) {
      throw const LinkException('Catalog page changed');
    }
    return result;
  }

  Future<void> play({
    required CompanionSession session,
    required LinkCatalogPage page,
    required LinkCatalogEntry track,
    required bool Function() current,
    required PlayerController? phone,
    Future<void>? abort,
    List<LinkCatalogPage> loaded = const [],
  }) async {
    final device = session.currentDevice;
    final index = page.entries.indexOf(track);
    if (device == null || index < 0 || !current()) return;
    if (phone != null) {
      final selected = await grantPcTrack(session, device, track);
      if (!current()) return;
      await phone.playLinkQueue(
        [selected],
        covers: {
          if (track.coverId != null) track.id: pcTrackCover(session, track),
        },
        continuation: _after(page, index + 1, selected.sourceKey),
      );
      return;
    }
    if (!device.canControlPlayback) {
      throw const LinkException('Read-only library');
    }
    if (device.capabilities['catalogPlayback'] == true &&
        (filters == null ||
            device.capabilities['catalogPlaybackFilters'] == true)) {
      await session.playCatalog(
        track: track,
        kind: kind,
        page: page.page,
        query: query,
        filters: filters,
        sort: sort,
        parentKind: parentKind,
        parentId: parentId,
      );
      return;
    }
    // Old Players can only replace a finite queue. Include the next catalog
    // pages even when the user never scrolled. Never replay the write.
    const limit = 1024;
    final rows = page.entries
        .where((row) => row.kind == 'track' && (row.canPlay || row == track))
        .toList();
    final at = rows.indexOf(track);
    if (at < 0 || page.pageSize <= 0) return;
    final start = math.max(0, at - 20);
    final ids = rows.skip(start).take(limit).map((e) => e.id).toList();
    final cached = {for (final extra in loaded) extra.page: extra};
    // Keep the legacy path responsive even with a slow catalog. A failed
    // speculative read must not block a song the user can already select.
    final budget = Stopwatch()..start();
    for (
      var n = page.page + 1;
      current() && ids.length < limit && (n - 1) * page.pageSize < page.total;
      n++
    ) {
      LinkCatalogPage? extra = cached[n];
      if (extra == null) {
        if (budget.elapsedMilliseconds >= 1200) break;
        try {
          extra = await _read(session, n, abort: abort);
        } on LinkException catch (error) {
          if (error.authorizationRejected) rethrow;
          break;
        }
      }
      if (extra.entries.isEmpty || extra.pageSize != page.pageSize) break;
      ids.addAll(
        extra.entries
            .where((row) => row.kind == 'track' && row.canPlay)
            .map((row) => row.id)
            .take(limit - ids.length),
      );
      if (!extra.hasNext) break;
    }
    if (current()) await session.replaceQueue(ids, startIndex: at - start);
  }

  Map<String, Object?>? _after(
    LinkCatalogPage page,
    int offset,
    String sourceKey,
  ) {
    final done = offset >= page.entries.length;
    if (done && !page.hasNext) return null;
    final anchor = done ? null : page.entries[offset - 1];
    return {
      'sourceKey': sourceKey,
      'kind': kind.name,
      'query': query,
      'filters': ?filters,
      'sort': ?sort,
      'parentKind': ?parentKind?.name,
      'parentId': ?parentId,
      'page': page.page + (done ? 1 : 0),
      'skip': done ? 0 : offset,
      'anchor': ?anchor?.id,
      'member': ?anchor?.playlistItemId,
    };
  }

  /// Native playback requests a small batch of grants. Media3 keeps stable
  /// handles and renews grants at playback time, including CUE ranges.
  static Future<Map<String, Object?>> load(
    CompanionSession session,
    Map<Object?, Object?> cursor,
    bool Function() current,
    PlayerController player,
  ) async {
    final source = cursor['sourceKey'] as String;
    final device = session.currentDevice;
    if (device == null || source != linkPlaybackSourceKey(session, device)) {
      throw const LinkException('Playback source disconnected');
    }
    final scope = PcCatalogPlayback(
      kind: LinkCatalogKind.values.byName(cursor['kind'] as String),
      query: cursor['query'] as String,
      filters: cursor['filters'] as String?,
      sort: cursor['sort'] as String?,
      parentKind: cursor['parentKind'] == null
          ? null
          : LinkCatalogParent.values.byName(cursor['parentKind'] as String),
      parentId: cursor['parentId'] as String?,
    );
    var pageNumber = cursor['page'] as int;
    var start = cursor['skip'] as int;
    void checkSession() {
      if (!current() ||
          session.currentDevice == null ||
          linkPlaybackSourceKey(session, session.currentDevice!) != source) {
        throw const LinkException('Playback source changed');
      }
    }

    for (;;) {
      checkSession();
      final page = await scope._read(session, pageNumber);
      checkSession();
      if (start > 0) {
        final anchor = page.entries.elementAtOrNull(start - 1);
        if (anchor == null ||
            anchor.id != cursor['anchor'] ||
            anchor.playlistItemId != cursor['member']) {
          throw const LinkException('Catalog order changed');
        }
      }
      final tracks = <LocalLinkTrack>[];
      final covers = <String, LinkCatalogEntry>{};
      var end = start;
      while (end < page.entries.length && tracks.length < 12) {
        final batch = page.entries
            .skip(end)
            .take(math.min(4, 12 - tracks.length))
            .toList();
        final grants = await Future.wait(
          batch.map((row) async {
            if (row.kind != 'track' || !row.canPlay) return null;
            try {
              return await grantPcTrack(session, device, row);
            } on LinkException catch (error) {
              if (error.status == 404 || error.status == 415) return null;
              rethrow;
            }
          }),
        );
        checkSession();
        for (final row in batch) {
          if (row.coverId != null) covers[row.id] = row;
        }
        end += batch.length;
        tracks.addAll(grants.nonNulls);
      }
      if (tracks.isNotEmpty || !page.hasNext || page.entries.isEmpty) {
        player.rememberLinkCovers(source, {
          for (final entry in covers.entries)
            entry.key: pcTrackCover(session, entry.value),
        });
        return {
          'tracks': [for (final track in tracks) track.playbackArguments],
          if (tracks.isNotEmpty)
            'continuation': ?scope._after(page, end, source),
        };
      }
      pageNumber++;
      start = 0;
    }
  }
}
