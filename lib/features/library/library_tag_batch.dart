import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/edit_scaffold.dart';
import '../../l10n/localization.dart';
import '../tag_editor/tag_change_review.dart';
import 'track.dart';

enum _TagOperation { keep, replace, clear }

class LibraryTagBatch extends StatefulWidget {
  const LibraryTagBatch({
    super.key,
    required this.tracks,
    required this.library,
    this.onApplied,
  });

  final List<Track> tracks;
  final LocalMusicLibrary library;
  final ValueChanged<Set<String>>? onApplied;

  @override
  State<LibraryTagBatch> createState() => _BatchState();
}

class _BatchState extends State<LibraryTagBatch> {
  final _operations = <String, _TagOperation>{};
  final _values = <String, String>{};
  bool _applied = false;

  _TagOperation _operation(String key) =>
      _operations[key] ?? _TagOperation.keep;

  String? _problem(AppLocalizations l, String key) {
    if (_operation(key) != _TagOperation.replace) return null;
    final value = _values[key]?.trim() ?? '';
    if (value.isEmpty) return l.tagRequired;
    if (value.contains('\u0000')) return l.tagInvalidText;
    if (key == 'year' &&
        (!RegExp(r'^[0-9]{1,4}$').hasMatch(value) || int.parse(value) < 1)) {
      return l.tagYearInvalid;
    }
    if (value.length > LocalTrackTags.maxTextLength) return l.tagTextTooLong;
    return null;
  }

  Future<void> _review() async {
    if (_operations.keys.any((key) => _problem(context.l10n, key) != null)) {
      return;
    }
    FocusScope.of(context).unfocus();
    final patch = <String, Object>{
      for (final entry in _operations.entries)
        if (entry.value != _TagOperation.keep)
          entry.key: switch ((entry.key, entry.value)) {
            ('year', _TagOperation.clear) => 0,
            ('year', _) => int.parse(_values[entry.key]!.trim()),
            (_, _TagOperation.clear) => '',
            _ => _values[entry.key]!.trim(),
          },
    };
    final done = await reviewDeviceTagChanges(
      context,
      widget.library,
      [for (final track in widget.tracks) (track: track, patch: patch)],
      onApplied: (ids) {
        widget.onApplied?.call(ids);
        if (mounted) setState(() => _applied = true);
      },
    );
    if (mounted &&
        done == true &&
        ModalRoute.of(context)?.isCurrent == true &&
        Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = {
      'artist': l.libraryArtists,
      'album': l.albums,
      'albumArtist': l.tagAlbumArtist,
      'composer': l.composer,
      'genre': l.genre,
      'year': l.year,
    };
    final valid =
        widget.tracks.isNotEmpty &&
        _operations.values.any((value) => value != _TagOperation.keep) &&
        labels.keys.every((key) => _problem(l, key) == null);
    return EditScaffold(
      dirty:
          !_applied && _operations.values.any((op) => op != _TagOperation.keep),
      title: l.libraryBatchTags,
      action: FilledButton(
        onPressed: valid ? _review : null,
        child: Text(l.tagReviewTitle),
      ),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.trackCount(widget.tracks.length)),
            Text(l.tagBatchOperationsHint),
            for (final field in labels.entries)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      enabled: _operation(field.key) != _TagOperation.clear,
                      keyboardType: field.key == 'year'
                          ? TextInputType.number
                          : TextInputType.text,
                      decoration: InputDecoration(
                        labelText: field.value,
                        errorText: _problem(l, field.key),
                      ),
                      onChanged: (value) => setState(() {
                        _applied = false;
                        _values[field.key] = value;
                        _operations[field.key] = _TagOperation.replace;
                      }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<_TagOperation>(
                    key: ValueKey('tag-operation-${field.key}'),
                    value: _operation(field.key),
                    items: [
                      DropdownMenuItem(
                        value: _TagOperation.keep,
                        child: Text(l.tagBatchKeep),
                      ),
                      DropdownMenuItem(
                        value: _TagOperation.replace,
                        child: Text(l.tagBatchReplace),
                      ),
                      if (field.key != 'artist')
                        DropdownMenuItem(
                          value: _TagOperation.clear,
                          child: Text(l.tagBatchClear),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() {
                          _applied = false;
                          _operations[field.key] = value;
                        });
                      }
                    },
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
