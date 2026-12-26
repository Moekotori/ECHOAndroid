import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_actions.dart';

typedef PlaylistOrderItem = ({String id, String title, String artist});

/// Where [PlaylistOrderPage] reads a playlist's order and saves each move.
abstract interface class PlaylistOrderSource {
  Future<List<PlaylistOrderItem>> load();

  /// Moves [itemId] to where [anchorId] is. False when it was not saved.
  Future<bool> move(String itemId, String anchorId);

  /// Called once on leaving, with how many moves were saved.
  void close(int saved);
}

/// Reorders device playlist [playlistId] in Room.
class DevicePlaylistOrderPage extends StatelessWidget {
  const DevicePlaylistOrderPage({super.key, required this.playlistId});
  final String playlistId;

  @override
  Widget build(BuildContext context) =>
      PlaylistOrderPage(source: _DeviceOrder(playlistId));
}

final class _DeviceOrder implements PlaylistOrderSource {
  _DeviceOrder(this.playlistId);
  final String playlistId;
  int? _revision;
  bool get _filePlaylist => playlistId.startsWith('files:');

  static const _collections = LocalCollections();
  static const _pageSize = 50;
  static const _parallelPages = 4;

  Future<({int total, int? revision, List<PlaylistOrderItem> tracks})> _page(
    int page,
  ) async {
    final result = await _collections.page(
      LocalCollectionKind.songs,
      parent: LocalCollectionParent.playlist,
      parentId: playlistId,
      page: page,
    );
    final tracks = <PlaylistOrderItem>[];
    int? revision;
    for (final entry in result.entries) {
      final track = entry.track;
      final member = entry.member;
      if (_filePlaylist && track != null) {
        tracks.add((id: track.id, title: track.title, artist: track.artist));
        continue;
      }
      if (track == null ||
          member == null ||
          (revision != null && revision != member.revision)) {
        throw const FormatException('Playlist entries changed');
      }
      revision = member.revision;
      tracks.add((
        id: '${member.id}',
        title: track.title,
        artist: track.artist,
      ));
    }
    return (total: result.total, revision: revision, tracks: tracks);
  }

  @override
  Future<List<PlaylistOrderItem>> load() async {
    final first = await _page(1);
    final items = [...first.tracks];
    final pages = (first.total + _pageSize - 1) ~/ _pageSize;
    for (var from = 2; from <= pages; from += _parallelPages) {
      final batch = await Future.wait([
        for (
          var page = from;
          page < from + _parallelPages && page <= pages;
          page++
        )
          _page(page),
      ]);
      for (final page in batch) {
        if (page.revision != first.revision) {
          throw const FormatException('Playlist entries changed');
        }
        items.addAll(page.tracks);
      }
    }
    _revision = first.revision;
    return items;
  }

  @override
  Future<bool> move(String itemId, String anchorId) async {
    if (_filePlaylist) {
      return _collections.moveFileMember(playlistId, itemId, anchorId);
    }
    final revision = _revision;
    if (revision == null) return false;
    final saved = await _collections.moveMember(
      playlistId,
      int.parse(itemId),
      int.parse(anchorId),
      revision,
    );
    if (saved == null) return false;
    _revision = saved;
    return true;
  }

  @override
  void close(int saved) {
    if (saved > 0) localCollectionChanges.value++;
  }
}

/// Drag-to-reorder for a user playlist. Drops apply on screen at once; the
/// writes run one after another in the background and the list re-reads the
/// saved order if one of them fails.
class PlaylistOrderPage extends StatefulWidget {
  const PlaylistOrderPage({super.key, required this.source, this.artistLabel});
  final PlaylistOrderSource source;
  final String Function(BuildContext, String)? artistLabel;

  @override
  State<PlaylistOrderPage> createState() => _PlaylistOrderPageState();
}

class _PlaylistOrderPageState extends State<PlaylistOrderPage> {
  // The page keeps the source it opened with; a rebuilt parent passes an equal one.
  late final _source = widget.source;

  List<PlaylistOrderItem>? _items;
  bool _failed = false;
  Future<void> _writes = Future.value();
  int _saved = 0, _epoch = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void dispose() {
    unawaited(_writes.whenComplete(() => _source.close(_saved)));
    super.dispose();
  }

  Future<void> _reload() async {
    final epoch = ++_epoch;
    setState(() {
      _items = null;
      _failed = false;
    });
    try {
      final items = await _source.load();
      if (mounted && epoch == _epoch) setState(() => _items = items);
    } on Exception {
      if (mounted && epoch == _epoch) setState(() => _failed = true);
    }
  }

  void _move(int from, int to) {
    final items = _items;
    if (items == null || from == to) return;
    final itemId = items[from].id, anchorId = items[to].id;
    setState(() => items.insert(to, items.removeAt(from)));
    final epoch = _epoch;
    _writes = _writes.then((_) async {
      var saved = false;
      try {
        // A failed write invalidates the anchors of the writes queued after it.
        if (epoch == _epoch) {
          saved = await _source.move(itemId, anchorId);
        }
      } on Exception {
        saved = false;
      }
      if (saved) _saved++;
      if (epoch != _epoch || saved) return;
      if (!mounted) {
        _epoch++;
        return;
      }
      showEchoToast(context, context.l10n.libraryActionFailed);
      await _reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.playlistOrder)),
      body: Swap(
        child: _failed
            ? Center(
                key: const ValueKey('error'),
                child: TextButton(onPressed: _reload, child: Text(l10n.retry)),
              )
            : items == null
            ? const Center(
                key: ValueKey('loading'),
                child: CircularProgressIndicator(),
              )
            : items.isEmpty
            ? Align(
                key: const ValueKey('empty'),
                alignment: const Alignment(0, -.5),
                child: EchoEmptyState(
                  icon: Icons.queue_music_rounded,
                  title: l10n.emptyPlaylist,
                ),
              )
            : ReorderableListView.builder(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
                buildDefaultDragHandles: false,
                itemCount: items.length,
                onReorderItem: _move,
                itemBuilder: (context, i) => ListTile(
                  key: ValueKey(items[i].id),
                  leading: Text('${i + 1}'),
                  title: Text(
                    items[i].title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    widget.artistLabel?.call(context, items[i].artist) ??
                        items[i].artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: ReorderableDragStartListener(
                    index: i,
                    child: Icon(
                      Icons.drag_handle,
                      semanticLabel: l10n.playlistOrder,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
