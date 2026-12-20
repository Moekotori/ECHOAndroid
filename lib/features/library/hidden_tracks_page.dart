import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_actions.dart';
import 'track.dart';

const _tools = LocalLibraryTools();

Future<void> hideDeviceTrack(BuildContext context, Track track) async {
  final l = context.l10n;
  final confirmed = await showEchoDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l.hideTrack),
      content: Text('${track.title}\n\n${l.hideTrackDetail}'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l.hideTrack),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    if (await _tools.hideTrack(track.id) > 0) localCollectionChanges.value++;
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}

class HiddenTracksPage extends StatefulWidget {
  const HiddenTracksPage({super.key});

  @override
  State<HiddenTracksPage> createState() => _HiddenTracksPageState();
}

class _HiddenTracksPageState extends State<HiddenTracksPage> {
  static const _pageSize = 50;
  int _offset = 0;
  bool _busy = false;
  late Future<List<LibraryToolRow>> _rows = _tools.hiddenTracks(_offset);

  void _load(int offset) {
    setState(() {
      _offset = offset;
      _rows = _tools.hiddenTracks(offset);
    });
  }

  Future<void> _restore([String? id]) async {
    if (_busy) return;
    final l = context.l10n;
    if (id == null) {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.restoreAllHiddenConfirm),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l.restoreAllHidden),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() => _busy = true);
    try {
      final count = id == null
          ? await _tools.restoreAllHidden()
          : await _tools.restoreHidden(id);
      if (count > 0) localCollectionChanges.value++;
      if (!mounted) return;
      if (id == null) {
        _load(0);
      } else {
        final items = await _tools.hiddenTracks(_offset);
        if (!mounted) return;
        if (items.isEmpty && _offset > 0) {
          _load(_offset - _pageSize);
        } else {
          _rows = Future.value(items);
        }
      }
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.hiddenTracks)),
      body: SafeArea(
        child: FutureBuilder<List<LibraryToolRow>>(
          future: _rows,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => _load(0),
                  child: Text(l.retry),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = snapshot.requireData;
            if (rows.isEmpty && _offset == 0) {
              return Center(child: Text(l.noHiddenTracks));
            }
            final next = rows.length > _pageSize;
            final enabled =
                !_busy && snapshot.connectionState == ConnectionState.done;
            return Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: enabled ? () => _restore() : null,
                    child: Text(l.restoreAllHidden),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    key: ValueKey(_offset),
                    itemCount: next ? _pageSize : rows.length,
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      return ListTile(
                        title: Text(
                          row['title'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [row['artist'], row['album']]
                              .whereType<String>()
                              .where((s) => s.isNotEmpty)
                              .join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: l.restoreHiddenTrack,
                          icon: const Icon(Icons.visibility_outlined),
                          onPressed: enabled
                              ? () => _restore(row['id'] as String)
                              : null,
                        ),
                      );
                    },
                  ),
                ),
                if (_offset > 0 || next)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      TextButton(
                        onPressed: enabled && _offset > 0
                            ? () => _load(_offset - _pageSize)
                            : null,
                        child: Text(l.previousPage),
                      ),
                      Text('${1 + _offset ~/ _pageSize}'),
                      TextButton(
                        onPressed: enabled && next
                            ? () => _load(_offset + _pageSize)
                            : null,
                        child: Text(l.nextPage),
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
