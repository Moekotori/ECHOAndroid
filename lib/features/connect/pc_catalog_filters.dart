import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';

typedef _Pick = ({String label, Object value, bool exclude});

class PcFilters {
  const PcFilters._(this._items, this.encoded);
  static const empty = PcFilters._({}, null);

  final Map<String, _Pick> _items;
  final String? encoded;
  int get count => _items.length;
  bool get albumArtists => _items.containsKey('albumArtists');
  bool get likedAlbums => _items.containsKey('likedAlbums');
  bool get dependsOnPlaylists =>
      _items.containsKey('Playlist') || _items.containsKey('Liked');
}

Future<PcFilters?> showPcFilters(
  BuildContext context,
  LinkCatalog catalog,
  LinkCatalogKind kind,
  PcFilters value,
  Map<String, dynamic>? facts,
) => showEchoSheet<PcFilters>(
  context,
  builder: (_) => _Filters(catalog, kind, value, facts),
);

class _Filters extends StatefulWidget {
  const _Filters(this.catalog, this.kind, this.value, this.facts);
  final LinkCatalog catalog;
  final LinkCatalogKind kind;
  final PcFilters value;
  final Map<String, dynamic>? facts;
  @override
  State<_Filters> createState() => _FiltersState();
}

class _FiltersState extends State<_Filters> {
  late final _items = Map.of(widget.value._items);
  final _abort = Completer<void>();
  final _values = <LinkFacet, Map<String, String>>{};
  LinkFacet? _loading;

  @override
  void dispose() {
    _abort.complete();
    super.dispose();
  }

  void _apply() {
    try {
      final filters = encodeLinkFilters([
        for (final e in _items.entries)
          if (e.key != 'albumArtists' && e.key != 'likedAlbums')
            e.value.exclude ? {'Exclude': e.value.value} : e.value.value,
      ]);
      Navigator.pop(context, PcFilters._(Map.unmodifiable(_items), filters));
    } on LinkException {
      showEchoToast(context, context.l10n.linkFailure);
    }
  }

  void _choose(String field, String label, Object value) {
    setState(() {
      if (_items[field]?.label == label) {
        _items.remove(field);
      } else {
        _items[field] = (label: label, value: value, exclude: false);
      }
    });
  }

  Future<void> _facet(LinkFacet facet, String label) async {
    if (_loading != null) return;
    setState(() => _loading = facet);
    try {
      final values = _values[facet] ??= await widget.catalog.facets(
        facet,
        abort: _abort.future,
      );
      if (!mounted) return;
      if (values.isEmpty) {
        showEchoToast(context, context.l10n.pcLocationMissing);
        return;
      }
      setState(() => _loading = null);
      final selected = await showEchoSheet<String>(
        context,
        builder: (context) => SheetFrame(
          title: label,
          children: [
            for (final row in values.entries)
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  title: Text(row.value),
                  onTap: () => Navigator.pop(context, row.key),
                ),
              ),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      final value = switch (facet) {
        LinkFacet.playlist || LinkFacet.genre => selected,
        _ => int.parse(selected),
      };
      setState(
        () => _items[facet.field] = (
          label: values[selected]!,
          value: {facet.field: value},
          exclude: false,
        ),
      );
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.linkFailure);
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Widget _group(String field, String heading, Map<String, Object?> choices) {
    return ExpansionTile(
      title: Text(heading),
      trailing: _items[field] == null ? null : Text(_items[field]!.label),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Wrap(
            spacing: 6,
            children: [
              for (final choice in choices.entries)
                ChoiceChip(
                  label: Text(choice.key),
                  selected: _items[field]?.label == choice.key,
                  onSelected: (_) =>
                      _choose(field, choice.key, {field: choice.value}),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tracks =
        widget.kind == LinkCatalogKind.songs ||
        widget.kind == LinkCatalogKind.liked;
    final albums = widget.kind == LinkCatalogKind.albums;
    final discs =
        (widget.facts?['discs'] as List?)?.whereType<int>() ?? const <int>[];
    final discTitles = widget.facts?['discTitles'] as Map?;
    final facets = {
      LinkFacet.year: l.releaseYear,
      LinkFacet.decade: l.byDecade,
      LinkFacet.genre: l.genre,
      LinkFacet.playlist: l.playlist,
      if (tracks) LinkFacet.topPlayed: l.mostPlayedTracks,
    };
    return SheetFrame(
      title: l.filters,
      action: TextButton(
        onPressed: () => setState(_items.clear),
        child: Text(l.reset),
      ),
      footer: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: FilledButton(onPressed: _apply, child: Text(l.apply)),
      ),
      children: [
        Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final entry in _items.entries)
                        InputChip(
                          label: Text(
                            entry.value.exclude
                                ? '${l.pcExclude} · ${entry.value.label}'
                                : entry.value.label,
                          ),
                          onPressed:
                              const {
                                'albumArtists',
                                'likedAlbums',
                              }.contains(entry.key)
                              ? null
                              : () {
                                  final item = entry.value;
                                  setState(
                                    () => _items[entry.key] = (
                                      label: item.label,
                                      value: item.value,
                                      exclude: !item.exclude,
                                    ),
                                  );
                                },
                          onDeleted: () =>
                              setState(() => _items.remove(entry.key)),
                        ),
                    ],
                  ),
                ),
              if (albums)
                SwitchListTile(
                  title: Text(l.pcLikedAlbums),
                  value: _items.containsKey('likedAlbums'),
                  onChanged: (_) =>
                      _choose('likedAlbums', l.pcLikedAlbums, true),
                ),
              if (widget.kind == LinkCatalogKind.artists)
                SwitchListTile(
                  title: Text(l.tagAlbumArtist),
                  value: _items.containsKey('albumArtists'),
                  onChanged: (_) =>
                      _choose('albumArtists', l.tagAlbumArtist, true),
                ),
              if (widget.kind != LinkCatalogKind.liked)
                SwitchListTile(
                  title: Text(l.favoritesOnly),
                  value: _items.containsKey('Liked'),
                  onChanged: (_) => _choose('Liked', l.favoritesOnly, 'Liked'),
                ),
              if (tracks)
                SwitchListTile(
                  title: const Text('CUE'),
                  value: _items.containsKey('Cue'),
                  onChanged: (_) => _choose('Cue', 'CUE', 'Cue'),
                ),
              if (discs.length > 1)
                _group('Disc', l.tagDiscNumber, {
                  for (final d in discs) '$d · ${discTitles?['$d'] ?? 'CD'}': d,
                }),
              for (final field in facets.entries)
                ListTile(
                  title: Text(field.value),
                  trailing: _loading == field.key
                      ? const CircularProgressIndicator()
                      : const Icon(Icons.chevron_right),
                  onTap: () => _facet(field.key, field.value),
                ),
              _group('Format', l.fileFormat, {
                for (final f in [
                  'Flac',
                  'Mp3',
                  'Wav',
                  'Aiff',
                  'Alac',
                  'Aac',
                  'Ogg',
                  'Opus',
                  'Dsd',
                ])
                  f.toUpperCase(): f,
                l.pcOther: 'Other',
              }),
              _group('Rate', l.sampleRate, {
                for (final hz in [
                  22050,
                  32000,
                  44100,
                  48000,
                  88200,
                  96000,
                  176400,
                  192000,
                  352800,
                  384000,
                  705600,
                  768000,
                ])
                  '$hz Hz': {'Pcm': hz},
                'DSD': 'Dsd',
                l.pcOther: 'Other',
              }),
              _group('BitDepth', l.pcDepth, {
                for (final b in [8, 16, 20, 24, 32, 64]) '$b bit': b,
              }),
              _group('Lyrics', l.lyrics, {
                l.pcHasLyrics: 'With',
                l.pcNoLyrics: 'Without',
                l.lyricsWordTiming: 'WithWordTiming',
                l.pcNoTiming: 'WithoutWordTiming',
              }),
              _group('Vocal', l.pcInstrumental, {
                l.pcInstrumental: 'Instrumental',
                l.pcWithVocals: 'ExcludeInstrumental',
              }),
              _group('Rating', l.rating, {
                l.trackUnrated: null,
                for (var i = 1; i <= 5; i++) '★' * i: i,
              }),
              _group('Attachment', l.pcAttachment, {
                'PDF': 'Pdf',
                l.pcBackCover: 'Back',
                l.pcExtra: 'Extra',
              }),
            ],
          ),
        ),
      ],
    );
  }
}
