import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'collection_receipt.dart';
import 'remote_controller.dart';
import '../../design/echo_dialog.dart';

typedef _Json = Map<String, dynamic>;

class IosPlaylistSyncPage extends StatefulWidget {
  const IosPlaylistSyncPage({
    super.key,
    required this.remote,
    required this.session,
    required this.audio,
  });
  final RemoteController remote;
  final CompanionSession session;
  final IosAudioFiles audio;

  @override
  State<IosPlaylistSyncPage> createState() => _IosPlaylistSyncPageState();
}

class _IosPlaylistSyncPageState extends State<IosPlaylistSyncPage> {
  List<({String key, String name, int local, int remote})> _rows = [];
  bool _busy = false;
  bool _limitedPc = false;
  Object? _error;
  LinkCollectionSync get _pc => widget.session.collectionSync;
  bool get _current =>
      mounted &&
      identical(widget.session, widget.remote.companion) &&
      widget.remote.connectedDevice != null;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (_current) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Iterable<_Json> _maps(Object? value) =>
      (value as List? ?? const []).cast<Map>().map(_Json.from);
  String _key(_Json row) => row['syncKey'] as String? ?? 'ios:${row['id']}';
  List<String> _ids(_Json? row) =>
      (row?['trackIds'] as List? ?? const []).cast<String>();

  Iterable<_Json> _collections(Map<Object?, Object?> catalog) sync* {
    final liked =
        (catalog['favorites'] as List? ?? const [])
            .cast<String>()
            .toSet()
            .toList()
          ..sort();
    yield {'syncKey': 'favorites', 'name': '', 'trackIds': liked};
    yield* _maps(catalog['playlists']).where((row) => _key(row) != 'favorites');
  }

  Future<void> _load() async {
    final pc = await _pc.collections(isCurrent: () => _current);
    if (!_current) return;
    final phone = await widget.audio.catalog();
    if (!_current) return;
    final local = {for (final row in _collections(phone)) _key(row): row};
    final remote = {
      for (final row in _maps(pc['collections'])) row['key'] as String: row,
    };
    setState(() {
      _limitedPc = pc['mayBeTruncated'] == true;
      _rows = [
        for (final key in {...local.keys, ...remote.keys})
          (
            key: key,
            name: key == 'favorites'
                ? context.l10n.libraryFavorites
                : (local[key]?['name'] ?? remote[key]?['name']) as String,
            local: _ids(local[key]).length,
            remote: remote[key]?['trackCount'] as int? ?? 0,
          ),
      ];
    });
  }

  _Json _ref(_Json track) => {
    'title': _bounded(track['title']),
    'artist': _bounded(track['artist']),
    'album': _bounded(track['album']),
    'durationMs': (track['durationMs'] as int? ?? 0).clamp(0, 86400000),
  };

  String _bounded(Object? value, {int units = 500}) {
    final buffer = StringBuffer();
    for (final rune in (value as String? ?? '').runes) {
      if (rune == 0) continue;
      units -= rune > 0xffff ? 2 : 1;
      if (units < 0) break;
      buffer.writeCharCode(rune);
    }
    return buffer.toString();
  }

  Future<void> _review(String key) => _run(() async {
    final pc = await _pc.snapshot(key);
    if (!_current) return;
    final catalog = await widget.audio.catalog();
    if (!mounted || !_current) return;
    final favorites = key == 'favorites';
    final phone = _collections(
      catalog,
    ).where((row) => _key(row) == key).firstOrNull;
    final tracks = {
      for (final row in _maps(catalog['tracks'])) row['id'] as String: row,
    };
    final ids = _ids(phone);
    final phoneRefs = [
      for (final id in ids)
        if (tracks[id] case final row?) _ref(row),
    ];
    final pcRefs = _maps(pc['tracks']).toList();
    // Relinking a file may change a match without changing the playlist or its song ids.
    final selected = ids.toSet();
    final keys = pcRefs.map(_songKey).toSet();
    Map<String, Object> candidates(Iterable<_Json> rows) => {
      for (final row in rows)
        if (selected.contains(row['id']) || keys.contains(_songKey(row)))
          row['id'] as String: (
            row['title'],
            row['artist'],
            row['album'],
            row['durationMs'],
            row['available'] != false,
          ),
    };
    final matchIndex = <(String, String), List<_Json>>{};
    for (final row in tracks.values) {
      if (row['available'] != false) {
        (matchIndex[_songKey(row)] ??= []).add(row);
      }
    }
    List<String> match(List<_Json> refs) => [
      for (final ref in refs)
        ?_matchIosSyncTrack(ref, matchIndex[_songKey(ref)] ?? const []),
    ];
    final incoming = match(pcRefs);
    final choice = await showEchoDialog<String>(
      context: context,
      builder: (dialog) {
        final l = dialog.l10n;
        return AlertDialog(
          title: Text(l.linkSyncPreview),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${l.thisPhone} · ${l.trackCount(ids.length)}'),
              Text('${l.computer} · ${l.trackCount(pcRefs.length)}'),
              if (pc['exists'] == true)
                Text(
                  l.linkSyncResult(
                    incoming.length,
                    pcRefs.length - incoming.length,
                  ),
                ),
              Text(l.linkSyncReviewHint),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            if (phone != null)
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'phone'),
                child: Text(l.linkSyncFromPhone),
              ),
            if (pc['exists'] == true)
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'pc'),
                child: Text(l.linkSyncFromPc),
              ),
            if (phone != null && pc['exists'] == true)
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'merge'),
                child: Text(l.linkSyncMerge),
              ),
          ],
        );
      },
    );
    if (choice == null || !_current) return;
    final now = await _pc.snapshot(key);
    if (!_current) return;
    if (now['revision'] != pc['revision']) {
      throw const LinkException(
        'Collection changed after preview',
        status: 409,
      );
    }
    final localNow = await widget.audio.catalog();
    if (!mounted || !_current) return;
    final current = _collections(
      localNow,
    ).where((row) => _key(row) == key).firstOrNull;
    if (current?['name'] != phone?['name'] ||
        !listEquals(_ids(current), ids) ||
        !mapEquals(
          candidates(tracks.values),
          candidates(_maps(localNow['tracks'])),
        )) {
      throw const LinkException(
        'Collection changed after preview',
        status: 409,
      );
    }
    Object mergeKey(_Json ref) =>
        _matchIosSyncTrack(ref, matchIndex[_songKey(ref)] ?? const []) ??
        (_songKey(ref), _text(ref['album']), ref['durationMs']);
    final desired = choice == 'merge'
        ? _merge(phoneRefs, pcRefs, mergeKey)
        : choice == 'phone'
        ? phoneRefs
        : pcRefs;
    final unavailable = ids.any(
      (id) => tracks[id] == null || tracks[id]?['available'] == false,
    );
    var matched = 0, missing = 0;
    var kept = false;
    // A missing local reference cannot safely authorize removing its counterpart on the PC.
    if (choice != 'pc' && phoneRefs.length != ids.length) {
      showEchoToast(context, context.l10n.linkSyncLocalTrackMissing);
      return;
    }
    final downloaded = choice == 'merge'
        ? _merge(ids, incoming, (id) => id)
        : incoming;
    final keeping =
        choice != 'merge' && (incoming.length < pcRefs.length || unavailable);
    final ordered = keeping ? _merge(downloaded, ids, (id) => id) : downloaded;
    if ((choice != 'pc' && desired.length > 10000) ||
        (choice != 'phone' && ordered.length > 10000)) {
      showEchoToast(context, context.l10n.linkSyncTooLarge);
      return;
    }
    if (choice != 'pc') {
      final planned = <String, dynamic>{
        'key': key,
        'name': _bounded(
          choice == 'merge' ? pc['name'] : phone!['name'],
          units: 100,
        ),
        'exists': true,
        'tracks': desired,
      };
      final report = await _pc.replace(pc['revision'] as String, planned);
      if (!_current) return;
      final saved = await _pc.snapshot(key);
      if (!_current) return;
      if (!confirmedCollectionState(pc, saved, planned, report)) {
        throw const LinkException(
          'PC collection changed during sync',
          status: 409,
        );
      }
      matched += report['matched'] as int;
      missing += report['missing'] as int;
      kept = report['keptExisting'] == true;
    }
    if (!_current) return;
    if (choice != 'phone') {
      matched += incoming.length;
      missing += pcRefs.length - incoming.length;
      kept |= keeping;
      if (favorites) {
        await widget.audio.replaceFavorites(
          expectedIds: ids,
          trackIds: ordered.toSet().toList(),
        );
      } else {
        await widget.audio.replacePlaylist(
          id: phone?['id'] as String?,
          name: choice == 'merge'
              ? phone!['name'] as String
              : pc['name'] as String,
          trackIds: ordered,
          expectedIds: phone == null ? null : ids,
          expectedName: phone?['name'] as String?,
          syncKey: key,
        );
      }
    }
    if (mounted && _current) {
      showEchoToast(
        context,
        context.l10n.linkSyncResult(matched, missing),
        icon: kept ? Icons.sync : null,
        detail: kept ? context.l10n.linkSyncKept : null,
      );
      await _load();
    }
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(l.linkCollectionSync),
          actions: [
            IconButton(
              onPressed: _busy || !_current ? null : () => _run(_load),
              tooltip: l.reload,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        // 连接中断与歌单列表之间淡入淡出；失败、空态行展开、收起。
        body: Swap(
          child: !_current
              ? Center(
                  key: const ValueKey('offline'),
                  child: Text(l.remoteConnectionInterrupted),
                )
              : ListView(
                  key: const ValueKey('list'),
                  children: [
                    BusyBar(busy: _busy),
                    if (_limitedPc)
                      ListTile(title: Text(l.linkSyncOlderListLimit)),
                    Presence(
                      visible: _error != null,
                      child: ListTile(
                        title: Text(switch (_error) {
                          LinkException(status: 409) ||
                          PlatformException(
                            code: 'iosPlaylistChanged',
                          ) => l.linkSyncChanged,
                          LinkException(status: 413) => l.linkSyncTooLarge,
                          _ => l.linkFailure,
                        }),
                      ),
                    ),
                    Presence(
                      visible: !_busy && _error == null && _rows.isEmpty,
                      child: ListTile(title: Text(l.libraryNoEntries)),
                    ),
                    for (final row in _rows)
                      ListTile(
                        title: Text(row.name),
                        subtitle: Text(
                          '${l.thisPhone} ${row.local} · ${l.computer} ${row.remote}',
                        ),
                        trailing: const Icon(Icons.sync),
                        enabled: !_busy,
                        onTap: () => _review(row.key),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

String _text(Object? value) => (value as String? ?? '').trim().toLowerCase();
(String, String) _songKey(_Json row) =>
    (_text(row['title']), _text(row['artist']));

String? _matchIosSyncTrack(_Json ref, List<_Json> candidates) {
  final album = _text(ref['album']);
  final duration = ref['durationMs'] as int? ?? 0;
  final matches = candidates
      .where(
        (row) =>
            (album.isEmpty || _text(row['album']) == album) &&
            (duration == 0 ||
                ((row['durationMs'] as int? ?? 0) - duration).abs() <= 2000),
      )
      .take(2)
      .toList();
  return matches.length == 1 ? matches.single['id'] as String : null;
}

List<T> _merge<T, K>(List<T> first, List<T> second, K Function(T) key) {
  final counts = <K, int>{};
  for (final item in first) {
    counts.update(key(item), (count) => count + 1, ifAbsent: () => 1);
  }
  return [
    ...first,
    for (final item in second)
      if (counts.update(key(item), (count) => count - 1, ifAbsent: () => -1) <
          0)
        item,
  ];
}
