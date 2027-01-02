import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../connect/remote_controller.dart';
import '../plugins/plugin_controller.dart';

typedef SubscriptionAccount = ({SubscriptionKind kind, String id, String name});
typedef SourceOptions = ({List<SubscriptionSource> rows, int? next});
typedef FeedPage = ({
  List<FeedSong> songs,
  int? next,
  int? total,
  String? revision,
  bool truncated,
});
typedef FeedSong = ({
  String id,
  String title,
  String artist,
  String? album,
  int durationMs,
});

class SubscriptionFeeds {
  SubscriptionFeeds(this.remote, this.plugins);
  final RemoteController remote;
  final PluginController plugins;
  static const nav = NavidromeLibrary();
  static const local = LocalCollections();

  Future<List<SubscriptionAccount>> accounts(String folderLabel) async {
    final device = remote.connectedDevice;
    final list = <SubscriptionAccount>[
      (kind: SubscriptionKind.folder, id: '', name: folderLabel),
      if (device != null && (device.id?.isNotEmpty ?? false))
        (
          kind: SubscriptionKind.pc,
          id: device.id!,
          name: 'Echo Link · ${device.name}',
        ),
      for (final p in plugins.sources)
        (kind: SubscriptionKind.plugin, id: p.id, name: p.name),
    ];
    try {
      final sources = await CloudLibrary.device?.sources();
      for (final s in sources?.entries ?? const <CloudSource>[]) {
        if (s.provider == CloudProvider.navidrome) {
          list.add((
            kind: SubscriptionKind.navidrome,
            id: s.id,
            name: s.name.isEmpty ? 'Navidrome' : 'Navidrome · ${s.name}',
          ));
        }
      }
    } on Exception {
      /* Other providers are independent. */
    }
    return list;
  }

  CompanionSession _pc(String id) {
    final session = remote.companion;
    if (session == null || remote.connectedDevice?.id != id) {
      throw const LinkException('Device changed');
    }
    return session;
  }

  Future<SourceOptions> choices(
    SubscriptionAccount account,
    int cursor,
    String query, {
    Future<void>? abort,
  }) async {
    final kind = account.kind, id = account.id;
    SubscriptionSource source(String key, String title) =>
        SubscriptionSource(kind, id, key, title);
    switch (kind) {
      case SubscriptionKind.folder:
        final data = await local.page(
          LocalCollectionKind.folders,
          page: cursor + 1,
          query: query,
        );
        return (
          rows: [
            for (final r in data.entries)
              source(r.id, r.id.isEmpty ? r.title : r.id),
          ],
          next:
              data.entries.isNotEmpty &&
                  cursor * 50 + data.entries.length < data.total
              ? cursor + 1
              : null,
        );
      case SubscriptionKind.pc:
        final session = _pc(id);
        final data = await session.catalog.browse(
          kind: LinkCatalogKind.playlists,
          page: cursor + 1,
          query: query,
          abort: abort,
        );
        if (!identical(session, _pc(id))) {
          throw const LinkException('Device changed');
        }
        return (
          rows: [
            for (final r in data.entries)
              if (r.kind == 'playlist') source(r.id, r.title),
          ],
          next: data.hasNext && data.entries.isNotEmpty ? cursor + 1 : null,
        );
      case SubscriptionKind.navidrome:
        final data = await nav.page(
          id,
          NavidromeView.playlists,
          offset: cursor,
          query: query,
        );
        return (
          rows: [for (final r in data.entries) source(r.key, r.name)],
          next: data.nextOffset,
        );
      case SubscriptionKind.plugin:
        final data = query.isEmpty
            ? await plugins.browseSource(id, null, cursor + 1)
            : await plugins.searchSource(id, query, cursor + 1);
        return (
          rows: [
            for (final r in data.collections)
              if (r.kind == 'playlist') source(r.id, r.title),
          ],
          next: data.hasMore ? cursor + 1 : null,
        );
    }
  }

  Object? identity(SubscriptionSource source) => switch (source.kind) {
    SubscriptionKind.pc =>
      remote.connectedDevice?.id == source.account && remote.companion != null
          ? remote.sessionKey
          : null,
    SubscriptionKind.plugin =>
      plugins.find(source.account)?.providesSource == true
          ? plugins.find(source.account)?.version
          : null,
    _ => source.account,
  };

  Future<FeedPage> read(
    SubscriptionSource source,
    int cursor, {
    Future<void>? abort,
  }) async {
    final account = source.account;
    switch (source.kind) {
      case SubscriptionKind.folder:
        final page = await local.page(
          LocalCollectionKind.songs,
          page: cursor + 1,
          parent: LocalCollectionParent.folder,
          parentId: source.id,
        );
        final tracks = page.entries.map((e) => e.track).nonNulls.toList();
        return (
          songs: [
            for (final t in tracks)
              (
                id: t.id,
                title: t.title,
                artist: t.artist,
                album: t.album,
                durationMs: t.duration.inMilliseconds,
              ),
          ],
          next:
              page.entries.isNotEmpty &&
                  cursor * 50 + page.entries.length < page.total
              ? cursor + 1
              : null,
          total: page.total,
          revision: null,
          truncated: tracks.length != page.entries.length,
        );
      case SubscriptionKind.pc:
        final session = _pc(account);
        final page = await session.catalog.browse(
          parentKind: LinkCatalogParent.playlist,
          parentId: source.id,
          page: cursor + 1,
          abort: abort,
        );
        if (!identical(_pc(account), session) ||
            page.page != cursor + 1 ||
            page.parent?['id'] != source.id) {
          throw const LinkException('Playlist changed');
        }
        return (
          songs: [
            for (final t in page.entries)
              (
                id: t.playlistItemId ?? t.id,
                title: t.title,
                artist: t.metadata['artist'] as String? ?? t.subtitle,
                album: t.metadata['album'] as String?,
                durationMs: (t.metadata['durationMs'] as num?)?.round() ?? 0,
              ),
          ],
          next: page.hasNext ? cursor + 1 : null,
          total: page.total,
          revision: null,
          truncated:
              page.entries.any((t) => t.kind != 'track' && t.kind != 'song') ||
              // Older hosts do not report missing playlist entries.
              page.parent?['hasUnmatchedTracks'] != false,
        );
      case SubscriptionKind.navidrome:
        final page = await nav.page(
          account,
          NavidromeView.playlistTracks,
          key: source.id,
          offset: cursor,
        );
        final songs = page.entries.map((r) => r.song).nonNulls.toList();
        return (
          songs: [
            for (final t in songs)
              (
                id: t.key,
                title: t.title.isNotEmpty ? t.title : t.name,
                artist: t.artist ?? '',
                album: t.album,
                durationMs: t.duration.inMilliseconds,
              ),
          ],
          next: page.nextOffset,
          total: page.playlist?.songCount,
          revision: page.revision,
          truncated:
              page.revision == null ||
              page.playlist?.key != source.id ||
              songs.length != page.entries.length,
        );
      case SubscriptionKind.plugin:
        final page = await plugins.browseSource(account, source.id, cursor + 1);
        return (
          songs: [
            for (final t in page.tracks)
              (
                id: t.id,
                title: t.title,
                artist: t.artist,
                album: t.album,
                durationMs: t.durationMs,
              ),
          ],
          next: page.hasMore ? cursor + 1 : null,
          total: null,
          revision: null,
          truncated: page.truncated || page.collections.isNotEmpty,
        );
    }
  }
}
