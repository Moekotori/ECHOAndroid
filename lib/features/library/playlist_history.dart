import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/empty_state.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_actions.dart' show localCollectionChanges;
import 'playlist_name_sheet.dart';

const _library = LocalCollections();

String playlistFailure(AppLocalizations l, Object error) => switch (error) {
  PlatformException(code: 'playlistTooLarge') => l.playlistTooLarge,
  PlatformException(code: 'playlistChanged') => l.playlistContentChanged,
  PlatformException(code: 'playlistHistoryMissing') => l.playlistHistoryMissing,
  _ => l.libraryActionFailed,
};

Future<bool> _restore(BuildContext context, Map row) async {
  final l = context.l10n;
  String? name;
  if (row['changed'] == true) {
    name = await askPlaylistName(
      context,
      draft: row['title'] as String,
      sourceName: l.playlistHistoryCopy,
    );
    if (!context.mounted || name == null) return false;
  }
  try {
    final result = await _library.restore(row['event'] as int, name: name);
    if (result == null) throw const FormatException();
    localCollectionChanges.value++;
    if (context.mounted) showEchoToast(context, l.playlistHistoryRestored);
    return true;
  } on Exception catch (error) {
    if (context.mounted) showEchoToast(context, playlistFailure(l, error));
    return false;
  }
}

/// Only offer a direct undo for the matching operation. Newer edits are
/// protected by the native revision check even after a route has closed.
void offerPlaylistUndo(
  BuildContext context,
  String id,
  String reason,
  String message,
  int started,
) {
  final l = context.l10n;
  final host = ScaffoldMessenger.maybeOf(context);
  if (host == null || Scaffold.maybeOf(context) == null) {
    showEchoToast(context, message, detail: l.playlistHistory);
    return;
  }
  final navigator = Navigator.of(context);
  host
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: l.playlistUndo,
          onPressed: () async {
            final target = navigator.overlay?.context;
            if (target == null || !target.mounted) return;
            try {
              final rows = (await _library.history()).where(
                (r) =>
                    r['id'] == id &&
                    r['reason'] == reason &&
                    (r['time'] as int) >= started,
              );
              if (!target.mounted) return;
              if (rows.length == 1) {
                await _restore(target, rows.first);
              } else {
                await navigator.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PlaylistHistoryPage(),
                  ),
                );
              }
            } on Exception catch (error) {
              if (target.mounted) {
                showEchoToast(target, playlistFailure(l, error));
              }
            }
          },
        ),
      ),
    );
}

class PlaylistHistoryPage extends StatefulWidget {
  const PlaylistHistoryPage({super.key});
  @override
  State<PlaylistHistoryPage> createState() => _PlaylistHistoryPageState();
}

class _PlaylistHistoryPageState extends State<PlaylistHistoryPage> {
  late Future<List<Map>> _rows = _library.history();
  bool _busy = false;

  void _reload() {
    final rows = _library.history()..ignore();
    setState(() {
      _busy = false;
      _rows = rows;
    });
  }

  Future<void> _act(Map row, {bool discard = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    var refresh = true;
    final l = context.l10n;
    try {
      if (discard) {
        final yes = await showEchoDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(l.playlistHistoryForget),
            content: Text(row['title'] as String),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(l.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(l.playlistHistoryDiscard),
              ),
            ],
          ),
        );
        if (!mounted || yes != true) {
          refresh = false;
          return;
        }
        await _library.forget(row['event'] as int);
      } else {
        await _restore(context, row);
      }
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, playlistFailure(l, error));
    } finally {
      if (mounted) {
        if (refresh) {
          _reload();
        } else {
          setState(() => _busy = false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.playlistHistory)),
      body: SafeArea(
        child: FutureBuilder<List<Map>>(
          future: _rows,
          builder: (context, state) {
            if (state.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state.hasError) {
              return Center(
                child: SingleChildScrollView(
                  child: EchoEmptyState(
                    title: l.playlistHistoryReadFailed,
                    action: l.retry,
                    onAction: _reload,
                  ),
                ),
              );
            }
            final rows = state.requireData;
            if (rows.isEmpty) {
              return Center(child: Text(l.playlistHistoryEmpty));
            }
            return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(l.playlistHistoryHint),
                ),
                for (final row in rows)
                  Builder(
                    builder: (context) {
                      final date = DateTime.fromMillisecondsSinceEpoch(
                        row['time'] as int,
                      );
                      final reason = switch (row['reason']) {
                        'subscription' => l.playlistSubscriptions,
                        'delete' => l.playlistHistoryDeleted,
                        'replace' => l.playlistHistoryReplaced,
                        'move' => l.playlistHistoryMoved,
                        _ => l.playlistHistoryRemoved,
                      };
                      final detail =
                          (row['id'] as String?)?.startsWith('local:rule:') ==
                              true
                          ? l.playlistSmart
                          : l.trackCount(row['count'] as int);
                      return ListTile(
                        title: Text(row['title'] as String),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('$reason · $detail'),
                            Text(
                              '${dates.formatShortDate(date)}  ${dates.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                            ),
                            if (row['changed'] == true)
                              Text(l.playlistHistoryCopy),
                            TextButton.icon(
                              onPressed: _busy ? null : () => _act(row),
                              icon: const Icon(Icons.restore_rounded),
                              label: Text(l.playlistHistoryRestore),
                            ),
                          ],
                        ),
                        trailing: IconButton(
                          tooltip: l.playlistHistoryDiscard,
                          onPressed: _busy
                              ? null
                              : () => _act(row, discard: true),
                          icon: const Icon(Icons.delete_forever_outlined),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
