import '../artist_info/artist_info_client.dart';
import '../library/track.dart';
import 'tag_write_plan.dart';

typedef MusicBrainzJson =
    Future<Map<String, dynamic>> Function(
      String path,
      Map<String, String> query,
    );

class MusicBrainzRelease {
  const MusicBrainzRelease(this.id, this.title, this.artist, this.description);
  final String id, title, artist, description;
}

class MusicBrainzTrack {
  const MusicBrainzTrack(
    this.title,
    this.artist,
    this.disc,
    this.number,
    this.durationMs,
    this.patch,
  );
  final String title, artist;
  final int disc, number, durationMs;
  final DeviceTagPatch patch;
}

class MusicBrainzReleases {
  MusicBrainzReleases({MusicBrainzJson? get})
    : _get = get ?? ArtistInfoClient.instance.musicBrainz;

  final MusicBrainzJson _get;
  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  Future<List<MusicBrainzRelease>> search(String title, String artist) async {
    String term(String value) =>
        '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
    final result = await _get('release/', {
      'query':
          'release:${term(title)}${artist.isEmpty ? '' : ' AND artist:${term(artist)}'}',
      'limit': '20',
    });
    return [
      for (final entry in _objects(result['releases']))
        if (_id.hasMatch(_text(entry['id'])) &&
            _text(entry['title']).isNotEmpty)
          MusicBrainzRelease(
            _text(entry['id']),
            _text(entry['title']),
            _artist(entry['artist-credit']),
            [
              _text(entry['date']),
              _text(entry['country']),
              _text(entry['barcode']),
              _text(entry['disambiguation']),
              _objects(entry['media'])
                  .map((item) => _text(item['format']))
                  .where((s) => s.isNotEmpty)
                  .toSet()
                  .join(' / '),
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
    ];
  }

  Future<List<MusicBrainzTrack>> tracks(MusicBrainzRelease release) async {
    if (!_id.hasMatch(release.id)) {
      throw const FormatException('Invalid release ID');
    }
    final result = await _get('release/${release.id}', {
      'inc': 'recordings+artist-credits+media',
    });
    final media = _objects(result['media']).toList();
    final date = _text(result['date']);
    final year = date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;
    final album = _text(result['title']);
    final albumArtist = _artist(result['artist-credit']);
    final tracks = <MusicBrainzTrack>[];
    for (final disc in media) {
      final discNumber = _number(disc['position']);
      final total = _number(disc['track-count']);
      for (final entry in _objects(disc['tracks'])) {
        final recording = entry['recording'];
        final data = recording is Map ? recording : const {};
        final title = _text(entry['title']).isEmpty
            ? _text(data['title'])
            : _text(entry['title']);
        final credit = _artist(entry['artist-credit']);
        final artist = credit.isEmpty ? _artist(data['artist-credit']) : credit;
        final number = _number(entry['position']);
        if (title.isEmpty) continue;
        tracks.add(
          MusicBrainzTrack(
            title,
            artist,
            discNumber,
            number,
            _number(entry['length'] ?? data['length']),
            {
              'title': title,
              if (artist.isNotEmpty) 'artist': artist,
              if (album.isNotEmpty) 'album': album,
              if (albumArtist.isNotEmpty) 'albumArtist': albumArtist,
              if (number > 0 && number <= 65535) 'trackNumber': number,
              if (discNumber > 0 && discNumber <= 65535)
                'discNumber': discNumber,
              if (total > 0 && total <= 65535) 'TRACKTOTAL': ['$total'],
              if (media.isNotEmpty) 'DISCTOTAL': ['${media.length}'],
              if (year != null && year > 0) 'year': year,
              if (year != null &&
                  year > 0 &&
                  RegExp(r'^\d{4}(-\d{2}(-\d{2})?)?$').hasMatch(date))
                'DATE': [date],
              'MUSICBRAINZ_ALBUMID': [release.id],
              if (_id.hasMatch(_text(data['id'])))
                'MUSICBRAINZ_TRACKID': [_text(data['id'])],
              if (_id.hasMatch(_text(entry['id'])))
                'MUSICBRAINZ_RELEASETRACKID': [_text(entry['id'])],
            },
          ),
        );
      }
    }
    return tracks;
  }
}

Map<int, int> suggestMusicBrainzPairs(
  List<Track> local,
  List<MusicBrainzTrack> remote,
) {
  String key(String title) =>
      title.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
  final pairs = <int, int>{};
  final used = <int>{};
  for (var index = 0; index < local.length; index++) {
    final item = local[index];
    final candidates = [
      for (var slot = 0; slot < remote.length; slot++)
        if (!used.contains(slot) && key(item.title) == key(remote[slot].title))
          slot,
    ];
    final numbered = candidates
        .where(
          (slot) =>
              item.trackNumber == remote[slot].number &&
              (item.discNumber ?? 1) == remote[slot].disc,
        )
        .toList();
    final timed = candidates
        .where(
          (slot) =>
              item.duration.inMilliseconds > 0 &&
              remote[slot].durationMs > 0 &&
              (item.duration.inMilliseconds - remote[slot].durationMs).abs() <=
                  2500,
        )
        .toList();
    final pick =
        numbered.singleOrNull ?? candidates.singleOrNull ?? timed.singleOrNull;
    if (pick != null) {
      used.add(pick);
      pairs[index] = pick;
    }
  }
  return pairs;
}

Iterable<Map<String, dynamic>> _objects(Object? list) =>
    list is List ? list.whereType<Map<String, dynamic>>() : const [];
String _text(Object? value) => value is String ? value.trim() : '';
int _number(Object? value) => value is int ? value : 0;
String _artist(Object? data) => _objects(data)
    .map((item) {
      final artist = item['artist'];
      final name = _text(item['name']);
      final join = item['joinphrase'];
      return (name.isNotEmpty
              ? name
              : artist is Map
              ? _text(artist['name'])
              : '') +
          (join is String ? join : '');
    })
    .join()
    .trim();
