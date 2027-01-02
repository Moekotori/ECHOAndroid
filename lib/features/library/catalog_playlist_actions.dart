import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_order_page.dart';
import 'playlist.dart';
import 'playlist_action_sheet.dart';
import 'playlist_cover.dart';
import 'playlist_name_sheet.dart';
import 'playlist_picker.dart';
import 'playlist_track_picker.dart';
import 'track.dart';
import 'track_search.dart';

/// 按目录读取的曲库（样例）的歌单操作，控件与本机曲库相同：
/// [PlaylistPicker] 选歌单，[PlaylistTrackPicker] 选歌，
/// [showPlaylistActions] 列操作，[PlaylistOrderPage] 排序。

/// [catalog] 能编辑歌单时返回它的编辑接口。
PlaylistAuthoring? playlistAuthoringOf(LibraryCatalog? catalog) {
  // 声明成 Object 才能提升到与 LibraryCatalog 无继承关系的能力接口。
  final Object? value = catalog;
  return value is PlaylistAuthoring ? value : null;
}

/// 曲目菜单「加入歌单」的回调。曲库或来源不能编辑歌单时返回 null。
Future<void> Function()? catalogPlaylistAdder(
  BuildContext context, {
  required LibraryCatalog? catalog,
  required LibrarySource source,
  required Track track,
}) {
  final authoring = playlistAuthoringOf(catalog);
  if (catalog == null ||
      authoring == null ||
      !authoring.canCreatePlaylist(source)) {
    return null;
  }
  return () => chooseCatalogPlaylist(
    context,
    catalog: catalog,
    authoring: authoring,
    source: source,
    tracks: [track],
  );
}

/// 选一个歌单（或新建）并把 [tracks] 加进去。加入了至少一首时返回 true。
Future<bool> chooseCatalogPlaylist(
  BuildContext context, {
  required LibraryCatalog catalog,
  required PlaylistAuthoring authoring,
  required LibrarySource source,
  required List<Track> tracks,
}) async {
  if (tracks.isEmpty) return false;
  List<Playlist> editable() => [
    for (final list in catalog.playlistsOf(source))
      if (authoring.canEdit(source, list)) list,
  ];
  Playlist? liked() =>
      catalog.playlistsOf(source).where((list) => list.favorites).firstOrNull;
  final hasLiked = liked() != null;
  final selection = await showEchoSheet<PlaylistDestination>(
    context,
    builder: (_) => PlaylistPicker(
      pending: tracks.length,
      liked: !hasLiked
          ? null
          : () async {
              final list = liked()!;
              return PlaylistTarget(
                id: PlaylistPicker.likedId,
                title: list.name,
                count: list.tracks.length,
                contains: tracks.where(list.tracks.contains).length,
                covers: const [],
              );
            },
      load: () async => [
        for (final list in editable())
          PlaylistTarget(
            id: list.id,
            title: list.name,
            count: list.tracks.length,
            contains: tracks.where(list.tracks.contains).length,
            covers: list.covers,
          ),
      ],
    ),
  );
  if (selection == null || !context.mounted) return false;
  try {
    final Playlist? target;
    if (selection.newName case final name?) {
      target = await authoring.createPlaylist(source, name);
    } else if (selection.id == PlaylistPicker.likedId) {
      target = liked();
    } else {
      target = editable().where((list) => list.id == selection.id).firstOrNull;
    }
    if (target == null) throw StateError('Playlist ${selection.id} is gone');
    if (!context.mounted) return false;
    return await _add(context, authoring, source, target, tracks);
  } on Object {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
    return false;
  }
}

/// 打开多选页，从该来源的曲库里挑歌加入 [playlist]。
Future<void> addSongsToCatalogPlaylist(
  BuildContext context, {
  required LibraryCatalog catalog,
  required PlaylistAuthoring authoring,
  required LibrarySource source,
  required Playlist playlist,
}) async {
  final index = TrackSearchIndex();
  final all = catalog.tracksOf(source);
  await Navigator.push<List<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => PlaylistTrackPicker.from(
        title: playlist.name,
        onAdd: (tracks) async {
          // The catalog skips existing songs and throws if the write fails.
          await _add(context, authoring, source, playlist, tracks);
          return {for (final track in tracks) track.id};
        },
        load: (query, offset, limit) async {
          final terms = searchTerms(query);
          final matches = [
            for (final track in all)
              if (index.matches(track, terms)) track,
          ];
          final page = matches.skip(offset).take(limit).toList();
          return (
            tracks: page,
            present: {
              for (final track in page)
                if (playlist.tracks.contains(track)) track.id,
            },
            nextOffset: offset + page.length < matches.length
                ? offset + page.length
                : null,
          );
        },
      ),
    ),
  );
}

Future<bool> _add(
  BuildContext context,
  PlaylistAuthoring authoring,
  LibrarySource source,
  Playlist playlist,
  List<Track> tracks,
) async {
  final l10n = context.l10n;
  final added = await authoring.addToPlaylist(source, playlist, tracks);
  if (!context.mounted) return added > 0;
  showEchoToast(
    context,
    added == 0
        ? l10n.playlistAlreadyHas
        : tracks.length == 1
        ? l10n.libraryTrackAdded
        : l10n.playlistAddedCount(added),
  );
  return added > 0;
}

/// 曲目菜单「从歌单移除」的回调。歌单不能编辑时返回 null。
/// 返回的回调在写入成功时得到 true，失败时已提示并得到 false。
Future<bool> Function()? catalogPlaylistRemover(
  BuildContext context, {
  required LibraryCatalog? catalog,
  required LibrarySource source,
  required Playlist playlist,
  required Track track,
}) {
  final authoring = playlistAuthoringOf(catalog);
  if (authoring == null || !authoring.canEdit(source, playlist)) return null;
  return () => _guard(
    context,
    () => authoring.removeFromPlaylist(source, playlist, [track]),
  );
}

/// 歌单的操作弹层并执行选中的操作。[inPage] 为 false 是在歌单列表里长按。
/// 歌单被删除时返回 true，歌单页据此退出。
Future<bool> showCatalogPlaylistActions(
  BuildContext context, {
  required LibraryCatalog catalog,
  required PlaylistAuthoring authoring,
  required LibrarySource source,
  required Playlist playlist,
  bool inPage = true,
}) async {
  final l10n = context.l10n;
  final cover = PlaylistCover(covers: playlist.covers, radius: 10);
  final action = await showPlaylistActions(
    context,
    title: playlist.name,
    cover: cover,
    detail: playlist.tracks.isEmpty
        ? l10n.emptyPlaylist
        : l10n.trackCountAndDuration(
            l10n.trackCount(playlist.tracks.length),
            formatSpan(playlist.duration, l10n),
          ),
    inPage: inPage,
    canSelect: false,
    canExport: false,
  );
  if (action == null || !context.mounted) return false;
  switch (action) {
    case PlaylistAction.add:
      await addSongsToCatalogPlaylist(
        context,
        catalog: catalog,
        authoring: authoring,
        source: source,
        playlist: playlist,
      );
    case PlaylistAction.order:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlaylistOrderPage(
            source: _CatalogOrder(catalog, authoring, source, playlist),
          ),
        ),
      );
    case PlaylistAction.rename:
      final name = await askPlaylistName(
        context,
        current: playlist.name,
        covers: playlist.covers,
      );
      if (name == null || !context.mounted) return false;
      await _guard(
        context,
        () => authoring.renamePlaylist(source, playlist, name),
      );
    case PlaylistAction.delete:
      final confirmed = await confirmPlaylistDelete(
        context,
        name: playlist.name,
        cover: cover,
      );
      if (!confirmed || !context.mounted) return false;
      return _guard(context, () => authoring.deletePlaylist(source, playlist));
    case PlaylistAction.care ||
        PlaylistAction.subscriptions ||
        PlaylistAction.play ||
        PlaylistAction.shuffle ||
        PlaylistAction.enqueue ||
        PlaylistAction.folder ||
        PlaylistAction.missing ||
        PlaylistAction.select ||
        PlaylistAction.export ||
        PlaylistAction.shortcut ||
        PlaylistAction.nfc ||
        PlaylistAction.rules ||
        PlaylistAction.pinHome ||
        PlaylistAction.copy ||
        PlaylistAction.cover ||
        PlaylistAction.share:
      break;
  }
  return false;
}

/// 执行一次写入，失败时提示。成功返回 true。
Future<bool> _guard(BuildContext context, Future<void> Function() write) async {
  try {
    await write();
    return true;
  } on Object {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
    return false;
  }
}

/// 排序页读写目录曲库里的歌单。每次按 ID 取最新的一份，拖动立即存回。
final class _CatalogOrder implements PlaylistOrderSource {
  const _CatalogOrder(this.catalog, this.authoring, this.source, this.playlist);
  final LibraryCatalog catalog;
  final PlaylistAuthoring authoring;
  final LibrarySource source;
  final Playlist playlist;

  List<Track> get _tracks => catalog
      .playlistsOf(source)
      .firstWhere((list) => list.id == playlist.id)
      .tracks;

  @override
  Future<List<PlaylistOrderItem>> load() async => [
    for (final track in _tracks)
      (id: track.id, title: track.title, artist: track.artist),
  ];

  @override
  Future<bool> move(String trackId, String anchorId) async {
    final tracks = _tracks;
    final from = tracks.indexWhere((track) => track.id == trackId);
    final to = tracks.indexWhere((track) => track.id == anchorId);
    if (from < 0 || to < 0) return false;
    await authoring.movePlaylistTrack(source, playlist, from, to);
    return true;
  }

  @override
  void close(int saved) {}
}
