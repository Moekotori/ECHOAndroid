import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../library/track.dart';
import 'musicbrainz_release.dart';
import 'tag_change_review.dart';
import '../../design/swap.dart';

class MusicBrainzTagPage extends StatefulWidget {
  const MusicBrainzTagPage({
    super.key,
    required this.library,
    required this.album,
    required this.tracks,
    this.releases,
  });
  final LocalMusicLibrary library;
  final Album album;
  final List<Track> tracks;
  final MusicBrainzReleases? releases;

  @override
  State<MusicBrainzTagPage> createState() => _MusicBrainzTagPageState();
}

class _MusicBrainzTagPageState extends State<MusicBrainzTagPage> {
  late final _client = widget.releases ?? MusicBrainzReleases();
  late final _title = TextEditingController(text: widget.album.title);
  late final _artist = TextEditingController(text: widget.album.artist);
  var _releases = <MusicBrainzRelease>[];
  var _remote = <MusicBrainzTrack>[];
  var _pairs = <int, int>{};
  MusicBrainzRelease? _release;
  bool _busy = false;
  bool _failed = false;
  bool _searched = false;

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _load(Future<void> Function() action) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search() => _load(() async {
    if (_title.text.trim().isEmpty) return;
    _release = null;
    _releases = await _client.search(_title.text.trim(), _artist.text.trim());
    _searched = true;
  });

  Future<void> _choose(MusicBrainzRelease release) => _load(() async {
    final remote = await _client.tracks(release);
    _release = release;
    _remote = remote;
    _pairs = suggestMusicBrainzPairs(widget.tracks, remote);
  });

  void _review() {
    reviewDeviceTagChanges(context, widget.library, [
      for (final pair in _pairs.entries)
        (track: widget.tracks[pair.key], patch: _remote[pair.value].patch),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final release = _release;
    final selected = _pairs.values.toSet();
    return Scaffold(
      appBar: AppBar(title: Text(l.tagMusicBrainz)),
      body: Column(
        children: [
          if (release == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextField(
                    controller: _title,
                    decoration: InputDecoration(labelText: l.tagAlbum),
                  ),
                  TextField(
                    controller: _artist,
                    decoration: InputDecoration(labelText: l.tagAlbumArtist),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : _search,
                    icon: const Icon(Icons.search),
                    label: Text(l.search),
                  ),
                ],
              ),
            )
          else
            ListTile(
              title: Text(release.title),
              subtitle: Text(release.description),
              trailing: TextButton(
                onPressed: _busy ? null : () => setState(() => _release = null),
                child: Text(l.tagChooseRelease),
              ),
            ),
          BusyBar(busy: _busy),
          ExpandReveal(
            open: _failed,
            child: ListTile(title: Text(l.tagMusicBrainzFailed)),
          ),
          Expanded(
            // 搜索结果、空结果与曲目配对之间淡入淡出。
            child: Swap(
              child: KeyedSubtree(
                key: ValueKey((release, _releases.isEmpty && _searched)),
                child: release == null
                    ? _releases.isEmpty && _searched
                          ? Center(child: Text(l.tagMusicBrainzEmpty))
                          : ListView.builder(
                              itemCount: _releases.length,
                              itemBuilder: (_, index) {
                                final item = _releases[index];
                                return ListTile(
                                  title: Text(item.title),
                                  subtitle: Text(
                                    [item.artist, item.description]
                                        .where((value) => value.isNotEmpty)
                                        .join('\n'),
                                  ),
                                  onTap: _busy ? null : () => _choose(item),
                                );
                              },
                            )
                    : ListView.builder(
                        itemCount: widget.tracks.length,
                        itemBuilder: (_, index) {
                          final current = _pairs[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(widget.tracks[index].title),
                                DropdownButton<int>(
                                  isExpanded: true,
                                  value: current ?? -1,
                                  items: [
                                    DropdownMenuItem(
                                      value: -1,
                                      child: Text(l.tagUnmatched),
                                    ),
                                    for (
                                      var slot = 0;
                                      slot < _remote.length;
                                      slot++
                                    )
                                      if (slot == current ||
                                          !selected.contains(slot))
                                        DropdownMenuItem(
                                          value: slot,
                                          child: Text(
                                            '${_remote[slot].disc}.${_remote[slot].number}  ${_remote[slot].title}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                  ],
                                  onChanged: (value) => setState(() {
                                    if (value == null || value < 0) {
                                      _pairs.remove(index);
                                    } else {
                                      _pairs[index] = value;
                                    }
                                  }),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: release == null
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                onPressed: _busy || _pairs.isEmpty ? null : _review,
                child: Text(l.tagReviewTitle),
              ),
            ),
    );
  }
}
