import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'artist_info.dart';

typedef _Article = ({
  String language,
  Uri url,
  String? biography,
  ArtistPortraitSource? portrait,
});

/// 按艺人名在线查资料。用 package:http，Android、iOS 与网页预览共用一份实现。
///
/// 结果在内存里缓存（上限 [_cacheLimit]），同一艺人的并发请求合并。
/// MusicBrainz 要求每秒不超过一次请求，这里串行排队。
class ArtistInfoClient {
  ArtistInfoClient({http.Client? client}) : _http = client ?? http.Client();

  static final instance = ArtistInfoClient();

  static const _cacheLimit = 48;
  static const _timeout = Duration(seconds: 12);
  static const _userAgent =
      'ECHOMobile/26.12 (https://github.com/moekotori/echoandroid)';

  final http.Client _http;
  final _cache = <String, ({ArtistInfo? info, DateTime expires})>{};
  final _pending = <String, Future<ArtistInfo?>>{};
  Future<void> _musicBrainzSlot = Future.value();

  /// 已缓存时同步返回，供页面首帧直接画出。
  ({bool hit, ArtistInfo? info}) cached(
    String name,
    String locale, {
    List<String> albums = const [],
  }) {
    final key = _key(name, locale, _albumHints(albums));
    final entry = _cache.remove(key);
    if (entry == null || !entry.expires.isAfter(DateTime.now())) {
      return (hit: false, info: null);
    }
    _cache[key] = entry;
    return (hit: true, info: entry.info);
  }

  /// 没有唯一匹配时返回 null；网络或解析失败时抛出，且不缓存。
  Future<ArtistInfo?> lookup(
    String name, {
    required String locale,
    List<String> albums = const [],
  }) {
    final hints = _albumHints(albums);
    final key = _key(name, locale, hints);
    final hit = cached(name, locale, albums: hints);
    if (hit.hit) return Future.value(hit.info);
    return _pending[key] ??= _load(name.trim(), locale, hints)
        .then((info) {
          final complete =
              info?.biography != null && info?.musicBrainzId != null;
          _cache[key] = (
            info: info,
            expires: DateTime.now().add(
              complete ? const Duration(days: 1) : const Duration(minutes: 15),
            ),
          );
          while (_cache.length > _cacheLimit) {
            _cache.remove(_cache.keys.first);
          }
          return info;
        })
        .whenComplete(() {
          _pending.remove(key);
        });
  }

  List<String> _albumHints(List<String> albums) => albums
      .map((title) => title.trim())
      .where((title) => title.isNotEmpty)
      .toSet()
      .take(3)
      .toList();

  String _key(String name, String locale, List<String> albums) => jsonEncode([
    locale,
    normalizeArtistName(name),
    albums.map(normalizeArtistName).toList()..sort(),
  ]);

  Future<ArtistInfo?> _load(
    String name,
    String locale,
    List<String> albums,
  ) async {
    if (normalizeArtistName(name).isEmpty) return null;
    final (lang, variant) = switch (locale) {
      'zh_Hant' => ('zh', 'zh-tw'),
      'zh' => ('zh', 'zh-cn'),
      final l => (const {'ja', 'ko', 'en'}.contains(l) ? l : 'en', null),
    };
    Map<String, dynamic>? artist;
    Exception? identityFailure;
    try {
      artist = await _identity(name, albums);
    } on Exception catch (error) {
      identityFailure = error;
    }
    if (artist != null) return _withWikipedia(artist, lang, variant);

    // Like desktop, an artist's biography can be found independently of MusicBrainz.
    final article = await _searchWikipedia(name, albums, lang, variant);
    if (article == null) {
      if (identityFailure != null) throw identityFailure;
      return null;
    }
    return ArtistInfo(
      name: name,
      biography: article.biography,
      wikipediaUrl: article.url.toString(),
      wikipediaLanguage: article.language,
      portrait: article.portrait,
      references: [ArtistReference('Wikipedia', article.url.toString())],
    );
  }

  Future<Map<String, dynamic>?> _identity(
    String name,
    List<String> albums,
  ) async {
    final search = await musicBrainz('artist/', {
      'query': 'artist:${luceneQuote(name)} OR alias:${luceneQuote(name)}',
      'limit': '25',
    });
    final candidates = artistCandidates(search, name);
    if (candidates.isEmpty) return null;
    final ids = <String>{};
    if (candidates.length > 1 && albums.isNotEmpty) {
      final credits = candidates.map((artist) => 'arid:${artist['id']}');
      for (final title in albums.where(isArtistAlbumEvidence)) {
        final groups = await musicBrainz('release-group/', {
          'query':
              'releasegroup:${luceneQuote(title)} AND (${credits.join(' OR ')})',
          'limit': '25',
        });
        ids.addAll(albumArtistIds(groups, title));
      }
    }
    final id = selectArtist(candidates, ids);
    if (id == null) return null;
    return musicBrainz('artist/$id', {
      'inc': 'aliases+genres+artist-rels+url-rels',
    });
  }

  Future<ArtistInfo> _withWikipedia(
    Map<String, dynamic> artist,
    String language,
    String? variant,
  ) async {
    final languages = {language, 'en', 'ja', 'zh', 'ko'}.toList();
    final titles = linkedWikipediaTitles(artist, languages);
    Map<String, dynamic>? entity;
    final linked = linkedWikidataId(artist);
    if (linked != null) {
      entity = await _optionalWiki(() => _entity(linked, languages));
      addSitelinks(entity, languages, titles);
    }
    if (titles.isEmpty) {
      // MusicBrainz 有时缺 Wiki 关联，按名字找并要求共享外部身份。
      final artistName = artist['name'] as String;
      final kana = RegExp('[぀-ヿ]').hasMatch(artistName);
      final names = {
        artistName,
        for (final a
            in (artist['aliases'] as List? ?? const [])
                .whereType<Map<String, dynamic>>())
          if (a['name'] is String) a['name'] as String,
      }.take(3).toList();
      final tryLangs = {kana ? 'ja' : language, language, 'en'}.take(3);
      search:
      for (final lang in tryLangs) {
        final pages = await _optionalWiki(() => _pages(lang, names, null));
        for (final page in pages ?? const <Map<String, dynamic>>[]) {
          if (!validWikiPage(page)) continue;
          final id = wikibaseItem(page);
          if (id == null) continue;
          final data = await _optionalWiki(() => _entity(id, languages));
          if (data == null || !matchesWikiEntity(artist, data)) continue;
          titles[lang] = page['title'] as String;
          addSitelinks(data, languages, titles);
          entity = data;
          break search;
        }
      }
    }
    for (final lang in languages.where(titles.containsKey)) {
      final pages = await _optionalWiki(
        () => _pages(lang, [titles[lang]!], lang == 'zh' ? variant : null),
      );
      final page = pages?.where(validWikiPage).firstOrNull;
      if (page == null) continue;
      final article = _article(page, lang);
      if (article == null) continue;
      if (entity == null && linked == null) {
        final id = wikibaseItem(page);
        if (id != null) {
          entity = await _optionalWiki(() => _entity(id, languages));
        }
      }
      return parseArtistInfo(
        artist,
        wikidata: entity,
        biography: article.biography,
        wikipediaUrl: article.url.toString(),
        wikipediaLanguage: article.language,
        portrait: article.portrait,
      );
    }
    return parseArtistInfo(artist, wikidata: entity);
  }

  /// Band posters never send local release titles. Prefer the roster's
  /// verified public identifier and reject similarly named solo acts.
  Future<ArtistPortraitSource?> bandPortrait(
    String name,
    String? id,
    String locale,
    bool Function() active,
  ) async {
    if (!active()) return null;
    final artist = id == null || id.isEmpty
        ? await _identity(name, const [])
        : await musicBrainz('artist/$id', {'inc': 'aliases+url-rels'});
    if (!active() ||
        artist == null ||
        !const {'Group', 'Orchestra', 'Choir'}.contains(artist['type']) ||
        (id != null && id.isNotEmpty && artist['id'] != id)) {
      return null;
    }
    final language = const {'zh', 'ja', 'en'}.contains(locale) ? locale : 'en';
    return (await _withWikipedia(artist, language, null)).portrait;
  }

  _Article? _article(Map<String, dynamic> page, String language) {
    final url = Uri.tryParse(page['fullurl'] as String? ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != '$language.wikipedia.org') {
      return null;
    }
    var extract = (page['extract'] as String?)?.trim();
    if (extract != null && extract.length > 5000) {
      extract = extract.substring(0, 5000);
    }
    return (
      language: language,
      url: url,
      biography: extract?.isNotEmpty == true ? extract : null,
      portrait: wikipediaPortrait(page, language),
    );
  }

  Future<_Article?> _searchWikipedia(
    String name,
    List<String> albums,
    String language,
    String? variant,
  ) async {
    final evidence = albums
        .where(isArtistAlbumEvidence)
        .map(luceneQuote)
        .toList();
    if (evidence.isEmpty) return null;
    final languages = {
      language,
      if (RegExp('[぀-ヿ]').hasMatch(name)) 'ja',
      'en',
    };
    final matches = await Future.wait(
      languages.map((lang) async {
        // Search the full article for a local album, then verify the entry describes the artist.
        final query = 'intitle:${luceneQuote(name)} (${evidence.join(' OR ')})';
        final pages = await _optionalWiki(
          () => _wikiPages(lang, {
            'generator': 'search',
            'gsrsearch': query,
            'gsrlimit': '5',
            'variant': ?(lang == 'zh' ? variant : null),
          }),
        );
        final candidates = pages
            ?.where((page) => matchesWikipediaArtist(page, name))
            .toList();
        if (candidates == null || candidates.length != 1) return null;
        return _article(candidates.single, lang);
      }),
    );
    return matches.nonNulls.firstOrNull;
  }

  Future<T?> _optionalWiki<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on Exception catch (error) {
      debugPrint('artist wiki lookup failed: $error');
      return null;
    }
  }

  Future<Map<String, dynamic>> _entity(
    String id,
    List<String> languages,
  ) async {
    final json = await _get(
      Uri.https('www.wikidata.org', '/w/api.php', {
        'action': 'wbgetentities',
        'format': 'json',
        'origin': '*',
        'ids': id,
        'props': 'sitelinks|claims',
        'sitefilter': languages.map((l) => '${l}wiki').join('|'),
      }),
    );
    final entities = json['entities'];
    final entity = entities is Map ? entities[id] : null;
    return entity is Map<String, dynamic> ? entity : const {};
  }

  Future<List<Map<String, dynamic>>> _pages(
    String language,
    List<String> titles,
    String? variant,
  ) => _wikiPages(language, {
    'titles': titles.map((t) => t.replaceAll('|', ' ')).join('|'),
    'variant': ?variant,
  });

  Future<List<Map<String, dynamic>>> _wikiPages(
    String language,
    Map<String, String> selection,
  ) async {
    final json = await _get(
      Uri.https('$language.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'origin': '*',
        'prop': 'extracts|info|pageprops|pageimages',
        'explaintext': '1',
        'exintro': '1',
        'exchars': '5000',
        'exlimit': '5',
        'inprop': 'url',
        'pithumbsize': '512',
        'pilimit': '5',
        'pilicense': 'free',
        'redirects': '1',
        ...selection,
      }),
    );
    final query = json['query'];
    final pages = query is Map ? query['pages'] : null;
    return pages is List
        ? pages.whereType<Map<String, dynamic>>().toList()
        : [];
  }

  /// Share the MusicBrainz rate limiter across artist and release lookups.
  Future<Map<String, dynamic>> musicBrainz(
    String path,
    Map<String, String> parameters,
  ) {
    final url = Uri.https('musicbrainz.org', '/ws/2/$path', {
      ...parameters,
      'fmt': 'json',
    });
    // 503 是限流，稍等再试一次。
    final slot = _musicBrainzSlot.then(
      (_) => _get(url).catchError(
        (_) =>
            Future.delayed(const Duration(milliseconds: 1600), () => _get(url)),
        test: (e) => e is _HttpStatus && e.code == 503,
      ),
    );
    _musicBrainzSlot = slot
        .catchError((_) => const <String, dynamic>{})
        .then((_) => Future.delayed(const Duration(milliseconds: 1100)));
    return slot;
  }

  Future<Map<String, dynamic>> _get(Uri url) async {
    final response = await _http
        .get(
          url,
          // 浏览器不允许脚本改 User-Agent，网页预览只带 Api-User-Agent 也不行（触发预检），一并省略。
          headers: kIsWeb
              ? null
              : const {'User-Agent': _userAgent, 'Api-User-Agent': _userAgent},
        )
        .timeout(_timeout);
    if (response.statusCode != 200) throw _HttpStatus(response.statusCode);
    if (response.bodyBytes.length > 4 * 1024 * 1024) {
      throw http.ClientException('response too large', url);
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is! Map<String, dynamic>) {
      throw http.ClientException('unexpected payload', url);
    }
    return body;
  }
}

class _HttpStatus implements Exception {
  const _HttpStatus(this.code);
  final int code;

  @override
  String toString() => 'HTTP $code';
}
