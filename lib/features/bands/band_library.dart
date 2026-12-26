import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import '../connect/pc_stream_track.dart';
import '../library/track.dart';
import 'band_directory.dart';
import 'band_matches.dart';

/// The display identity, recording credits and playback target are separate.
class BandRow {
  const BandRow(
    this.band, {
    this.count = 0,
    this.cover,
    this.tracks = const [],
    this.peer,
    this.names = const [],
  });

  final Band band;
  final int count;
  final CoverArt? cover;
  final List<Track> tracks;
  final LinkCatalogEntry? peer;
  final List<String> names;

  factory BandRow.fromPeer(
    BandDirectory directory,
    CompanionSession session,
    LinkCatalogEntry entry,
  ) {
    final band = directory.named(entry.title) ?? Band.extra(entry.title);
    return BandRow(
      band,
      count: entry.count ?? 0,
      peer: entry,
      cover: entry.coverId == null ? null : pcTrackCover(session, entry),
    );
  }

  LocalCollectionEntry get deviceEntry => LocalCollectionEntry.fromMap({
    'id': band.id,
    'title': band.name,
    'subtitle': '',
    'count': count,
    'coverId': cover?.localTrackId,
  });
}

typedef BandCandidate = ({
  String name,
  int count,
  Future<Iterable<String>> Function() albums,
});

/// No full song scan crosses the Android platform channel. The iOS and sample
/// catalogs already have their own per-source in-memory track snapshot.
class BandLibrary {
  BandLibrary(this.directory, this.matches, {this.tracks});
  final BandDirectory directory;
  final BandMatches matches;
  final List<Track>? tracks;
  final rows = <Band, BandRow>{};
  final _artists = <String, List<Track>>{};

  Iterable<Band> get _groups sync* {
    for (final band in directory.bands) {
      if (matches.choice(band.name) != false) yield band;
    }
    yield* matches.extras(directory);
  }

  Future<void> read(bool Function() current, {Band? addition}) async {
    if (tracks case final source?) {
      if (addition != null) {
        final songs = _artists[addition.name];
        if (songs != null && songs.isNotEmpty) {
          rows[addition] = BandRow(
            addition,
            count: songs.length,
            tracks: songs,
            names: [addition.name],
            cover: songs.first.cover,
          );
        }
        return;
      }
      for (final t in source) {
        for (final name in trackCredits(t)) {
          (_artists[name] ??= []).add(t);
        }
      }
      final indexed = <String, List<Track>>{};
      for (final group in _artists.entries) {
        (indexed[bandCreditKey(group.key)] ??= []).addAll(group.value);
      }
      for (final band in _groups) {
        final names = directory.credits(band);
        final songs = <Track>{
          for (final name in names) ...?indexed[bandCreditKey(name)],
        }.toList();
        if (songs.isEmpty) continue;
        rows[band] = BandRow(
          band,
          count: songs.length,
          tracks: songs,
          names: names,
          cover: songs.first.cover,
        );
      }
      return;
    }
    final pending = <String, Band>{};
    var keys = 0;
    Future<void> flush() async {
      if (pending.isEmpty) return;
      final request = {
        for (final band in pending.values) band.id: directory.credits(band),
      };
      final page = await const LocalCollections().page(
        LocalCollectionKind.bands,
        bandGroups: request,
        bandConflicts: bandConflicts,
      );
      if (!current()) return;
      for (final entry in page.entries) {
        final band = pending[entry.id];
        if (band == null || entry.count <= 0) continue;
        rows[band] = BandRow(
          band,
          count: entry.count,
          names: request[entry.id]!,
          cover: entry.coverId == null
              ? null
              : CoverArt(entry.id.hashCode, localTrackId: entry.coverId),
        );
      }
      pending.clear();
      keys = 0;
    }

    for (final band in addition != null ? [addition] : _groups) {
      final count = directory.credits(band).length;
      if (count == 0) continue;
      if (pending.length >= 256 || keys + count > 800) {
        await flush();
        if (!current()) return;
      }
      pending[band.id] = band;
      keys += count;
    }
    await flush();
  }

  static final _creditSeparator = RegExp(r'[;；\x00]');
  static Set<String> trackCredits(Track track) => {
    for (final text in [track.artist, ?track.albumArtist])
      for (final name in text.split(_creditSeparator))
        if (name.trim().isNotEmpty) name.trim(),
  };

  List<BandHit> search(String query, String category, bool local) =>
      directory.search(
        query: query,
        category: category,
        local: local,
        counts: {for (final row in rows.values) row.band: row.count},
      );

  Stream<BandCandidate> candidates(bool Function() active) async* {
    bool eligible(String name, int count) =>
        matches.eligible(directory, name, count);
    if (tracks != null) {
      for (final entry in _artists.entries) {
        if (!active()) return;
        if (eligible(entry.key, entry.value.length)) {
          yield (
            name: entry.key,
            count: entry.value.length,
            albums: () async => entry.value.take(48).map((t) => t.album),
          );
        }
      }
      return;
    }
    var after = '';
    while (active()) {
      final page = await const LocalCollections().page(
        LocalCollectionKind.bands,
        afterArtist: after,
      );
      if (!active() || page.entries.isEmpty || page.entries.last.id == after) {
        break;
      }
      after = page.entries.last.id;
      for (final entry in page.entries) {
        if (!active()) return;
        if (!eligible(entry.title, entry.count)) continue;
        yield (
          name: entry.title,
          count: entry.count,
          albums: () async {
            final songs = await const LocalCollections().page(
              LocalCollectionKind.songs,
              parent: LocalCollectionParent.artist,
              parentId: entry.id,
            );
            return songs.entries.map((e) => e.track?.album).nonNulls;
          },
        );
      }
      if (page.entries.length < 64) return;
    }
  }
}
