import 'dart:convert';

import 'package:echo_mobile/features/artist_info/artist_info.dart';
import 'package:echo_mobile/features/artist_info/artist_info_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _id = 'f46bd570-5768-462e-b84c-c7c993bbf47e';

Map<String, dynamic> _url(String type, String url) => {
  'type': type,
  'url': {'resource': url},
};

void main() {
  test('同名候选需要本地专辑佐证才选中', () {
    final search = {
      'artists': [
        {'id': _id, 'name': 'Eagles'},
        {'id': 'a46bd570-5768-462e-b84c-c7c993bbf47e', 'name': 'EAGLES'},
        {'id': 'not-an-mbid', 'name': 'Eagles'},
      ],
    };
    final candidates = artistCandidates(search, 'Eagles');
    expect(candidates, hasLength(2));
    expect(selectArtist(candidates, {}), isNull);
    expect(selectArtist(candidates, {_id}), _id);
  });

  test('社交账号只收主页链接，并合并 Wikidata 账号', () {
    final artist = {
      'id': _id,
      'name': 'Eagles',
      'type': 'Group',
      'life-span': {'begin': '1971', 'end': null},
      'relations': [
        _url('official homepage', 'https://eagles.com/'),
        _url('social network', 'https://www.instagram.com/eagles/'),
        _url('social network', 'https://www.instagram.com/p/abc123/'),
        _url('social network', 'http://twitter.com/eagles'),
        _url('youtube', 'https://www.youtube.com/watch?v=xyz'),
        _url('youtube', 'https://www.youtube.com/@eagles'),
        _url('discogs', 'https://www.discogs.com/artist/123'),
        {
          'type': 'member of band',
          'direction': 'backward',
          'ended': false,
          'artist': {'name': 'Don Henley'},
        },
        {
          'type': 'member of band',
          'direction': 'backward',
          'ended': true,
          'artist': {'name': 'Glenn Frey'},
        },
      ],
    };
    final wikidata = {
      'claims': {
        'P2002': [
          {
            'mainsnak': {
              'datavalue': {'value': 'eagles'},
            },
          },
        ],
        'P2003': [
          {
            'mainsnak': {
              'datavalue': {'value': 'eagles'},
            },
          },
        ],
      },
    };
    final info = parseArtistInfo(artist, wikidata: wikidata);
    expect(info.social.map((l) => l.kind), [
      ArtistLinkKind.official,
      ArtistLinkKind.instagram,
      ArtistLinkKind.x,
      ArtistLinkKind.youtube,
    ]);
    expect(info.social[2].url, 'https://twitter.com/eagles');
    expect(info.members, ['Don Henley']);
    expect(info.isGroup, isTrue);
    expect(info.references.map((r) => r.label), ['MusicBrainz', 'Discogs']);
  });

  test('Wiki 条目需与 MusicBrainz 共享身份', () {
    final artist = {'id': _id, 'name': 'Eagles'};
    expect(
      matchesWikiEntity(artist, {
        'claims': {
          'P434': [
            {
              'mainsnak': {
                'datavalue': {'value': _id},
              },
            },
          ],
        },
      }),
      isTrue,
    );
    expect(matchesWikiEntity(artist, {'claims': {}}), isFalse);
  });

  test('MusicBrainz 限流时按专辑核对艺人条目，缓存区分同名艺人', () async {
    final httpClient = MockClient((request) async {
      final url = request.url;
      if (url.host != 'en.wikipedia.org') return http.Response('', 503);
      expect(url.queryParameters['gsrsearch'], contains('"Hotel California"'));
      final page = {
        'ns': 0,
        'title': 'Eagles (band)',
        'fullurl': 'https://en.wikipedia.org/wiki/Eagles_(band)',
        'extract': 'The Eagles are a rock band.',
        'pageimage': 'Eagles.jpg',
        'thumbnail': {'source': 'https://thumb.wikimedia.org/Eagles.jpg'},
      };
      return http.Response(
        jsonEncode({
          'query': {
            'pages': [
              {...page, 'title': 'Eagles (album)'},
              page,
            ],
          },
        }),
        200,
      );
    });
    addTearDown(httpClient.close);
    final client = ArtistInfoClient(client: httpClient);
    const albums = ['Hotel California'];
    final info = await client.lookup('Eagles', locale: 'zh', albums: albums);
    expect(info?.biography, 'The Eagles are a rock band.');
    expect(info?.wikipediaLanguage, 'en');
    expect(info?.portrait?.image.host, 'thumb.wikimedia.org');
    expect(info?.portrait?.credit.path, '/wiki/File:Eagles.jpg');
    expect(client.cached('Eagles', 'zh', albums: albums).info, same(info));
    expect(client.cached('Eagles', 'zh', albums: ['Other Album']).hit, isFalse);
  });

  test('维基百科回退接受有辨识度的短专辑名和日语音乐人描述', () {
    expect(isArtistAlbumEvidence('LSC'), isTrue);
    expect(isArtistAlbumEvidence('OST'), isFalse);
    expect(
      matchesWikipediaArtist({
        'ns': 0,
        'title': 'ラブリーサマーちゃん',
        'extract': 'ラブリーサマーちゃんは、日本のシンガーソングライター。',
      }, 'ラブリーサマーちゃん'),
      isTrue,
    );
  });
}
