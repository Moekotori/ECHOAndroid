import 'package:echo_mobile/features/tag_editor/musicbrainz_release.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'release lookup stages edition metadata and keeps ambiguous tracks unmatched',
    () async {
      const id = '01234567-0000-1111-2222-333333333333';
      final sample = SampleLibrary().local.first;
      final client = MusicBrainzReleases(
        get: (path, query) async {
          if (path == 'release/') {
            expect(query['query'], contains('release:"'));
            return {
              'releases': [
                {
                  'id': id,
                  'title': 'Edition',
                  'date': '2001-02-03',
                  'country': 'JP',
                },
              ],
            };
          }
          expect(path, 'release/$id');
          return {
            'title': 'Edition',
            'date': '2001-02-03',
            'media': [
              {
                'position': 2,
                'track-count': 2,
                'tracks': [
                  {
                    'title': sample.title,
                    'position': 1,
                    'recording': {'id': id},
                  },
                  {'title': sample.title, 'position': 2},
                ],
              },
            ],
          };
        },
      );
      final release = (await client.search('Edition', '')).single;
      expect(release.description, contains('JP'));
      final tracks = await client.tracks(release);
      expect(tracks.first.patch['DATE'], ['2001-02-03']);
      expect(tracks.first.patch['discNumber'], 2);
      expect(tracks.first.patch['TRACKTOTAL'], ['2']);
      expect(tracks.first.patch['MUSICBRAINZ_TRACKID'], [id]);
      expect(suggestMusicBrainzPairs([sample], tracks), isEmpty);
      expect(suggestMusicBrainzPairs([sample], [tracks.first]), {0: 0});
    },
  );
}
