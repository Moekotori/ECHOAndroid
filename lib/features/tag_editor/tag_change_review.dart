import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import '../library/track.dart';
import 'tag_edit_error.dart';
import 'tag_write_plan.dart';

typedef ProposedTags = ({Track track, DeviceTagPatch patch});

/// 点击「完成」返回 true，返回键仅回到编辑页。
Future<bool?> reviewDeviceTagChanges(
  BuildContext context,
  LocalMusicLibrary library,
  List<ProposedTags> proposals, {
  ValueChanged<Set<String>>? onApplied,
}) => Navigator.of(context).push<bool>(
  MaterialPageRoute(
    builder: (_) => TagChangeReview(
      library: library,
      proposals: proposals,
      onApplied: onApplied,
    ),
  ),
);

class TagChangeReview extends StatefulWidget {
  const TagChangeReview({
    super.key,
    required this.library,
    required this.proposals,
    this.onApplied,
  });

  final LocalMusicLibrary library;
  final List<ProposedTags> proposals;
  final ValueChanged<Set<String>>? onApplied;

  @override
  State<TagChangeReview> createState() => _TagChangeReviewState();
}

class _TagChangeReviewState extends State<TagChangeReview> {
  final _changes =
      <({Track track, Map<String, Object?> before, DeviceTagPatch patch})>[];
  final _errors = <String, Exception>{};
  final _skipped = <String>{};
  final _saved = <String>{};
  bool _loading = true;
  bool _saving = false;
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<LocalTrackTags> _read(String id) async {
    final tags = await widget.library.readTrackTags(id);
    if (tags == null) throw PlatformException(code: 'trackMissing');
    if (!tags.canEdit) throw PlatformException(code: 'notEditable');
    return tags;
  }

  Future<void> _prepare() async {
    for (final proposal in widget.proposals) {
      if (!mounted) return;
      try {
        final tags = await _read(proposal.track.id);
        if (!mounted) return;
        final before = {
          for (final key in proposal.patch.keys) key: deviceTagValue(tags, key),
        };
        final patch = Map.of(proposal.patch)
          ..removeWhere((key, value) => sameTagValue(before[key], value));
        if (patch.isNotEmpty) {
          _changes.add((track: proposal.track, before: before, patch: patch));
        }
      } on Exception catch (error) {
        _errors[proposal.track.id] = error;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  bool _pending(String id) {
    final error = _errors[id];
    return !_skipped.contains(id) &&
        !_saved.contains(id) &&
        (error == null ||
            (canRetryTagEdit(error) &&
                !(error is PlatformException &&
                    error.code == 'tagSourceChanged')));
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    setState(() {
      _saving = true;
      _attempted = true;
    });
    final applied = <String>{};
    try {
      for (final change in _changes.where((row) => _pending(row.track.id))) {
        if (!mounted) return;
        final id = change.track.id;
        try {
          final fresh = await _read(id);
          final patch = Map.of(change.patch);
          for (final key in change.patch.keys) {
            final current = deviceTagValue(fresh, key);
            if (sameTagValue(current, change.patch[key])) {
              patch.remove(key);
            } else if (!sameTagValue(current, change.before[key])) {
              throw PlatformException(code: 'tagSourceChanged');
            }
          }
          if (patch.isNotEmpty) {
            await saveDeviceTagPatch(widget.library, id, patch);
          }
          _errors.remove(id);
          _saved.add(id);
          applied.add(id);
        } on Exception catch (error) {
          _errors[id] = error;
        }
        if (mounted) setState(() {});
      }
    } finally {
      if (applied.isNotEmpty) {
        widget.onApplied?.call(applied);
        localCollectionChanges.value++;
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  String _label(AppLocalizations l, String key) => switch (key) {
    'title' => l.tagTitle,
    'artist' => l.artist,
    'album' => l.tagAlbum,
    'albumArtist' => l.tagAlbumArtist,
    'composer' => l.composer,
    'genre' => l.genre,
    'year' => l.year,
    'trackNumber' => l.tagTrackNumber,
    'discNumber' => l.tagDiscNumber,
    LocalTrackTags.replayGainTrackKey => l.tagTrackGain,
    LocalTrackTags.replayGainAlbumKey => l.tagAlbumGain,
    LocalTrackTags.opusTrackGainKey => '${l.tagTrackGain} · R128',
    LocalTrackTags.opusAlbumGainKey => '${l.tagAlbumGain} · R128',
    'REPLAYGAIN_TRACK_PEAK' => l.tagTrackPeak,
    'REPLAYGAIN_ALBUM_PEAK' => l.tagAlbumPeak,
    'TRACKTOTAL' => l.tagTotalTracks,
    'DISCTOTAL' => l.tagTotalDiscs,
    'RELEASEDATE' => l.tagReleaseDate,
    _ => key,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final changedIds = _changes.map((row) => row.track.id).toSet();
    final pending = _changes.any((row) => _pending(row.track.id));
    final finished = _attempted && !_saving && !pending;
    final failedReads = widget.proposals
        .where(
          (row) =>
              _errors.containsKey(row.track.id) &&
              !changedIds.contains(row.track.id),
        )
        .toList();
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !_saving,
          title: Text(l.tagReviewTitle),
        ),
        // 读取差异时的转圈与核对列表之间淡入淡出。
        body: Swap(
          child: _loading
              ? const Center(
                  key: ValueKey('loading'),
                  child: CircularProgressIndicator(),
                )
              : Column(
                  key: const ValueKey('review'),
                  children: [
                    if (_attempted && !_saving)
                      Presence(
                        appear: true,
                        child: ListTile(
                          title: Text(
                            l.libraryBatchResult(_saved.length, _errors.length),
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView.builder(
                        itemCount:
                            _changes.length +
                            failedReads.length +
                            (_changes.isEmpty && failedReads.isEmpty ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (_changes.isEmpty && failedReads.isEmpty) {
                            return ListTile(title: Text(l.tagReviewNoChanges));
                          }
                          if (index >= _changes.length) {
                            final track =
                                failedReads[index - _changes.length].track;
                            return ListTile(
                              title: Text(track.title),
                              subtitle: Text(
                                tagEditError(l, _errors[track.id]!),
                              ),
                            );
                          }
                          final row = _changes[index];
                          final id = row.track.id;
                          String shown(String key, Object? value) {
                            final text = tagValueText(value);
                            if (key == LocalTrackTags.opusTrackGainKey ||
                                key == LocalTrackTags.opusAlbumGainKey) {
                              final raw = int.tryParse(text);
                              if (raw != null) {
                                return '${(raw / 256 + 5).toStringAsFixed(2)} dB';
                              }
                            }
                            return text.isEmpty ? '—' : text;
                          }

                          return CheckboxListTile(
                            value: !_skipped.contains(id),
                            onChanged: _saving || _attempted
                                ? null
                                : (selected) => setState(() {
                                    if (selected == true) {
                                      _skipped.remove(id);
                                    } else {
                                      _skipped.add(id);
                                    }
                                  }),
                            title: Text(row.track.title),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final entry in row.patch.entries)
                                  Text(
                                    l.tagReviewDifference(
                                      _label(l, entry.key),
                                      shown(entry.key, row.before[entry.key]),
                                      shown(entry.key, entry.value),
                                    ),
                                  ),
                                if (_errors[id] case final error?)
                                  Text(tagEditError(l, error)),
                                if (_saved.contains(id)) Text(l.tagSaved),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    BusyBar(busy: _saving),
                    SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: finished
                              ? () => Navigator.of(context).pop(true)
                              : !_saving && pending
                              ? _save
                              : null,
                          child: Text(
                            _saving
                                ? l.tagSaving
                                : finished
                                ? l.done
                                : _attempted
                                ? l.retry
                                : l.save,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
