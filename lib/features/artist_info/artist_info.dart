/// 艺人在线资料：MusicBrainz 身份 + Wikipedia 简介 + 社交账号。
///
/// 只作参考展示，不回写本地标签。匹配规则沿用 ECHOAndroid 的
/// `ArtistOnlineInfoParser` / `ArtistWikipediaClient`，社交账号沿用 PC 端
/// `artistOnlineSourcePresentation.ts` 与 `wikidata.mjs`。
library;

import 'package:flutter/foundation.dart';

enum ArtistLinkKind {
  official,
  instagram,
  youtube,
  x,
  facebook,
  tiktok,
  weibo,
  bilibili,
  bluesky,
  threads,
  soundcloud,
  bandcamp,
}

@immutable
class ArtistSocialLink {
  const ArtistSocialLink(this.kind, this.url, {this.handle});
  final ArtistLinkKind kind;
  final String url;

  /// 同一平台有多个账号时用来区分。
  final String? handle;
}

@immutable
class ArtistReference {
  const ArtistReference(this.label, this.url);
  final String label, url;
}

@immutable
class ArtistInfo {
  const ArtistInfo({
    required this.name,
    this.musicBrainzId,
    this.kind,
    this.area,
    this.begin,
    this.end,
    this.genres = const [],
    this.members = const [],
    this.biography,
    this.wikipediaUrl,
    this.wikipediaLanguage,
    this.portrait,
    this.social = const [],
    this.references = const [],
  });

  final String name;
  final String? musicBrainzId;

  /// MusicBrainz 的 `Person` / `Group` / `Orchestra` 等。
  final String? kind, area, begin, end;
  final List<String> genres, members;
  final String? biography, wikipediaUrl, wikipediaLanguage;
  final ArtistPortraitSource? portrait;
  final List<ArtistSocialLink> social;
  final List<ArtistReference> references;

  bool get isGroup => kind == 'Group' || kind == 'Orchestra' || kind == 'Choir';
}

typedef ArtistPortraitSource = ({Uri image, Uri credit});

// ---------------------------------------------------------------------------
// 解析

final _mbid = RegExp(r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$');
final _qid = RegExp(r'^Q[0-9]+$');

/// 比较名字时忽略大小写、全半角与标点。
String normalizeArtistName(String value) => value
    .toLowerCase()
    .replaceAllMapped(
      RegExp('[！-～]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0),
    )
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

String luceneQuote(String value) {
  final v = value.length > 250 ? value.substring(0, 250) : value;
  return '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;
List<Map<String, dynamic>> _objects(Map<String, dynamic>? json, String key) {
  final v = json?[key];
  return v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];
}

Map<String, dynamic>? _object(Map<String, dynamic>? json, String key) {
  final v = json?[key];
  return v is Map<String, dynamic> ? v : null;
}

/// 搜索结果里名字、排序名或别名与本地艺人名完全一致的候选。
List<Map<String, dynamic>> artistCandidates(
  Map<String, dynamic> search,
  String name,
) {
  final want = normalizeArtistName(name);
  if (want.isEmpty) return const [];
  final seen = <String>{};
  return [
    for (final a in _objects(search, 'artists'))
      if (_mbid.hasMatch(_text(a['id']) ?? '') &&
          [
            _text(a['name']),
            _text(a['sort-name']),
            for (final alias in _objects(a, 'aliases')) _text(alias['name']),
          ].whereType<String>().any((n) => normalizeArtistName(n) == want) &&
          seen.add(a['id'] as String))
        a,
  ];
}

/// 同名候选只靠本地专辑佐证区分，不按搜索排名挑。
String? selectArtist(
  List<Map<String, dynamic>> candidates,
  Set<String> albumArtistIds,
) {
  final pool = candidates.length <= 1
      ? candidates
      : candidates.where((c) => albumArtistIds.contains(c['id'])).toList();
  return pool.length == 1 ? pool.single['id'] as String : null;
}

Set<String> albumArtistIds(Map<String, dynamic> search, String album) {
  final want = normalizeArtistName(album);
  return {
    for (final g in _objects(search, 'release-groups'))
      if (normalizeArtistName(_text(g['title']) ?? '') == want)
        for (final credit in _objects(g, 'artist-credit'))
          ?_text(_object(credit, 'artist')?['id']),
  };
}

List<Uri> relationUrls(Map<String, dynamic> artist) => [
  for (final r in _objects(artist, 'relations'))
    ?Uri.tryParse(_text(_object(r, 'url')?['resource']) ?? ''),
].where((u) => u.hasScheme && u.host.isNotEmpty).toList();

String? linkedWikidataId(Map<String, dynamic> artist) {
  for (final u in relationUrls(artist)) {
    if (u.host == 'www.wikidata.org' || u.host == 'wikidata.org') {
      final id = u.pathSegments.isEmpty ? '' : u.pathSegments.last;
      if (_qid.hasMatch(id)) return id;
    }
  }
  return null;
}

/// MusicBrainz 直接给出的 Wikipedia 条目，按语言取标题。
Map<String, String> linkedWikipediaTitles(
  Map<String, dynamic> artist,
  List<String> languages,
) {
  final titles = <String, String>{};
  for (final u in relationUrls(artist)) {
    for (final lang in languages) {
      if (u.host == '$lang.wikipedia.org' && u.path.startsWith('/wiki/')) {
        titles[lang] = Uri.decodeComponent(u.path.substring(6));
      }
    }
  }
  return titles;
}

List<String> _claimValues(Map<String, dynamic>? entity, String property) {
  final claims = _object(entity, 'claims');
  return [
    for (final c in _objects(claims, property))
      ?_text(_object(_object(c, 'mainsnak'), 'datavalue')?['value']),
  ];
}

/// 只凭同名标题无法区分音乐人，要求共享一个外部身份。
bool matchesWikiEntity(
  Map<String, dynamic> artist,
  Map<String, dynamic> entity,
) {
  final ids = _claimValues(entity, 'P434');
  if (ids.isNotEmpty) return ids.contains(artist['id']);
  String trim(String p) => p.endsWith('/') ? p.substring(0, p.length - 1) : p;
  for (final link in relationUrls(artist)) {
    final host = link.host.replaceFirst(RegExp(r'^www\.'), '');
    final seg = link.pathSegments;
    final ok = switch (host) {
      'twitter.com' || 'x.com' => _claimValues(entity, 'P2002').any(
        (v) => seg.isNotEmpty && v.toLowerCase() == seg.first.toLowerCase(),
      ),
      'open.spotify.com' =>
        seg.length > 1 &&
            seg[0] == 'artist' &&
            _claimValues(entity, 'P1902').contains(seg[1]),
      'music.apple.com' =>
        seg.isNotEmpty && _claimValues(entity, 'P2850').contains(seg.last),
      _ => _claimValues(entity, 'P856').any((v) {
        final o = Uri.tryParse(v);
        return o != null &&
            o.host == link.host &&
            trim(o.path) == trim(link.path);
      }),
    };
    if (ok) return true;
  }
  return false;
}

void addSitelinks(
  Map<String, dynamic>? entity,
  List<String> languages,
  Map<String, String> titles,
) {
  final sites = _object(entity, 'sitelinks');
  for (final lang in languages) {
    final t = _text(_object(sites, '${lang}wiki')?['title']);
    if (t != null) titles[lang] = t;
  }
}

bool validWikiPage(Map<String, dynamic> page) =>
    !page.containsKey('missing') &&
    page['ns'] == 0 &&
    !(_object(page, 'pageprops')?.containsKey('disambiguation') ?? false);

bool isArtistAlbumEvidence(String title) {
  final normalized = normalizeArtistName(title);
  final minimum =
      RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]').hasMatch(title)
      ? 2
      : 3;
  return normalized.length >= minimum &&
      !const {
        'album',
        'bestof',
        'greatesthits',
        'live',
        'mix',
        'ost',
        'single',
        'thebest',
        'unknownalbum',
        'untitled',
        '未知专辑',
        '未知專輯',
        '精选',
        '精選',
      }.contains(normalized);
}

final _wikiTitleQualifier = RegExp(r'\s*[(（]([^()（）]+)[)）]\s*$');
final _wikiMusicRole = RegExp(
  r'\b(?:singer|musician|songwriter|composer|rapper|band|duo|orchestra|vocalist|pianist|guitarist|recording artist|music producer|(?:rock|pop|musical) group)\b|歌手|音乐家|音樂家|作曲家|乐队|樂隊|乐团|樂團|バンド|シンガー|ミュージシャン|グループ|音楽家|가수|음악가|밴드',
  caseSensitive: false,
);
final _wikiNonArtist = RegExp(
  r'\b(?:song|album|single|film|novel|politician|footballer|athlete)\b|歌曲|专辑|專輯|アルバム|シングル|정치인|음반',
  caseSensitive: false,
);

/// Search results already have local album evidence. Keep only an exact-name music biography.
bool matchesWikipediaArtist(Map<String, dynamic> page, String name) {
  final title = _text(page['title']);
  final extract = _text(page['extract']);
  if (!validWikiPage(page) || title == null || extract == null) return false;
  final qualifier = _wikiTitleQualifier.firstMatch(title);
  final base = qualifier == null ? title : title.substring(0, qualifier.start);
  final artist = normalizeArtistName(name);
  if (artist.isEmpty ||
      (normalizeArtistName(title) != artist &&
          normalizeArtistName(base) != artist)) {
    return false;
  }
  final description =
      _text(_object(page, 'pageprops')?['wikibase-shortdesc']) ?? '';
  if (_wikiNonArtist.hasMatch('${qualifier?[1] ?? ''} $description')) {
    return false;
  }
  return _wikiMusicRole.hasMatch('${qualifier?[1] ?? ''} $description') ||
      _wikiMusicRole.hasMatch(extract.split('\n').first);
}

ArtistPortraitSource? wikipediaPortrait(
  Map<String, dynamic> page,
  String language,
) {
  final filename = _text(page['pageimage']);
  final image = Uri.tryParse(
    _text(_object(page, 'thumbnail')?['source']) ?? '',
  );
  if (filename == null ||
      image == null ||
      image.scheme != 'https' ||
      !const {
        'upload.wikimedia.org',
        'thumb.wikimedia.org',
      }.contains(image.host) ||
      image.userInfo.isNotEmpty ||
      image.hasPort) {
    return null;
  }
  return (
    image: image.removeFragment(),
    credit: Uri.https('$language.wikipedia.org', '/wiki/File:$filename'),
  );
}

String? wikibaseItem(Map<String, dynamic> page) {
  final id = _text(_object(page, 'pageprops')?['wikibase_item']);
  return id != null && _qid.hasMatch(id) ? id : null;
}

// ---------------------------------------------------------------------------
// 社交账号

const _socialHosts = <String, ArtistLinkKind>{
  'instagram.com': ArtistLinkKind.instagram,
  'youtube.com': ArtistLinkKind.youtube,
  'twitter.com': ArtistLinkKind.x,
  'x.com': ArtistLinkKind.x,
  'facebook.com': ArtistLinkKind.facebook,
  'tiktok.com': ArtistLinkKind.tiktok,
  'weibo.com': ArtistLinkKind.weibo,
  'weibo.cn': ArtistLinkKind.weibo,
  'space.bilibili.com': ArtistLinkKind.bilibili,
  'bsky.app': ArtistLinkKind.bluesky,
  'threads.net': ArtistLinkKind.threads,
  'threads.com': ArtistLinkKind.threads,
  'soundcloud.com': ArtistLinkKind.soundcloud,
  'bandcamp.com': ArtistLinkKind.bandcamp,
};

/// 账号主页路径；排除帖子、视频、分享等单条内容链接。
final _accountPaths = <ArtistLinkKind, RegExp>{
  ArtistLinkKind.youtube: RegExp(
    r'^/(?:@[^/\s]+|(?:channel|user|c)/[\w-]+)/?$',
  ),
  ArtistLinkKind.instagram: RegExp(
    r'^/(?!p/|reels?/|stories/|explore/)[\w.]+/?$',
    caseSensitive: false,
  ),
  ArtistLinkKind.tiktok: RegExp(r'^/@[\w.]+/?$'),
  ArtistLinkKind.x: RegExp(
    r'^/(?!intent\b|share\b|home\b|search\b|i\b)\w{1,15}/?$',
    caseSensitive: false,
  ),
};

bool _hostMatches(String host, String domain) =>
    host == domain || host.endsWith('.$domain');

ArtistLinkKind? socialKindFor(Uri url) {
  final host = url.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  for (final e in _socialHosts.entries) {
    if (_hostMatches(host, e.key)) return e.value;
  }
  return null;
}

String? _handleOf(ArtistLinkKind kind, Uri url) {
  final segs = url.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isEmpty) return null;
  final last = segs.last;
  if (kind == ArtistLinkKind.youtube && segs.first == 'channel') return null;
  return last.startsWith('@') ? last : '@$last';
}

/// 只收 https、账号主页形态的链接，同一 URL 只留一次，最多 8 个。
class SocialLinkCollector {
  final _links = <ArtistSocialLink>[];
  final _seen = <String>{};
  ArtistSocialLink? _official;

  void addOfficial(String raw) {
    if (_official != null) return;
    final u = Uri.tryParse(raw);
    if (u == null || u.scheme != 'https' || u.host.isEmpty) return;
    if (socialKindFor(u) != null) return add(raw);
    _official = ArtistSocialLink(ArtistLinkKind.official, u.toString());
  }

  void add(String raw) {
    if (_links.length >= 8) return;
    var u = Uri.tryParse(raw);
    if (u == null || u.host.isEmpty) return;
    if (u.scheme == 'http') u = u.replace(scheme: 'https');
    if (u.scheme != 'https' || u.userInfo.isNotEmpty || u.hasPort) return;
    final kind = socialKindFor(u);
    if (kind == null) return;
    final pattern = _accountPaths[kind];
    if (pattern != null && !pattern.hasMatch(u.path)) return;
    final clean = Uri(
      scheme: 'https',
      host: u.host,
      path: u.path,
      query: u.hasQuery ? u.query : null,
    ).toString();
    // 同一账号可能挂在不同域名下（twitter.com / x.com、带不带 www）。
    final key =
        '${kind.name}${u.path.toLowerCase().replaceAll(RegExp(r'/$'), '')}'
        '${u.hasQuery ? '?${u.query}' : ''}';
    if (!_seen.add(key)) return;
    _links.add(ArtistSocialLink(kind, clean, handle: _handleOf(kind, u)));
  }

  /// Wikidata 账号属性 → 主页地址（同 PC 端 wikidata.mjs）。
  void addWikidata(Map<String, dynamic>? entity) {
    const accounts = [
      ('P2002', 'https://x.com/', r'^\w{1,15}$'),
      ('P2003', 'https://www.instagram.com/', r'^[\w.]{1,30}$'),
      ('P7085', 'https://www.tiktok.com/@', r'^[\w.]{1,24}$'),
      ('P2397', 'https://www.youtube.com/channel/', r'^UC[\w-]{22}$'),
      ('P2013', 'https://www.facebook.com/', r'^[\w.-]{1,100}$'),
      ('P3579', 'https://weibo.com/u/', r'^\d{1,20}$'),
    ];
    for (final (property, base, pattern) in accounts) {
      for (final id in _claimValues(entity, property)) {
        if (!RegExp(pattern).hasMatch(id) ||
            RegExp(r'^\.{1,2}$').hasMatch(id)) {
          continue;
        }
        add(base + id);
      }
    }
    for (final site in _claimValues(entity, 'P856')) {
      addOfficial(site);
    }
  }

  List<ArtistSocialLink> build() {
    // 同平台多个账号时才显示账号名；没有账号名可区分的（如 YouTube 频道 ID）只留第一个。
    final counts = <ArtistLinkKind, int>{};
    for (final l in _links) {
      counts[l.kind] = (counts[l.kind] ?? 0) + 1;
    }
    final shown = <ArtistLinkKind>{};
    return [
      ?_official,
      for (final l in _links)
        if (counts[l.kind] == 1)
          ArtistSocialLink(l.kind, l.url)
        else if (l.handle != null)
          l
        else if (shown.add(l.kind))
          ArtistSocialLink(l.kind, l.url),
    ];
  }
}

/// MusicBrainz 对艺人页给出的参考站点。
List<ArtistReference> artistReferences(
  Map<String, dynamic> artist, {
  String? wikipediaUrl,
}) {
  final refs = <ArtistReference>[
    if (wikipediaUrl != null) ArtistReference('Wikipedia', wikipediaUrl),
    ArtistReference(
      'MusicBrainz',
      'https://musicbrainz.org/artist/${artist['id']}',
    ),
  ];
  final labels = refs.map((r) => r.label).toSet();
  for (final u in relationUrls(artist)) {
    if (u.scheme != 'https') continue;
    final host = u.host.replaceFirst(RegExp(r'^www\.'), '');
    final label = _hostMatches(host, 'discogs.com')
        ? 'Discogs'
        : _hostMatches(host, 'allmusic.com')
        ? 'AllMusic'
        : _hostMatches(host, 'wikidata.org')
        ? 'Wikidata'
        : null;
    if (label != null && labels.add(label)) {
      refs.add(ArtistReference(label, u.toString()));
    }
  }
  return refs;
}

ArtistInfo parseArtistInfo(
  Map<String, dynamic> artist, {
  Map<String, dynamic>? wikidata,
  String? biography,
  String? wikipediaUrl,
  String? wikipediaLanguage,
  ArtistPortraitSource? portrait,
}) {
  final social = SocialLinkCollector();
  for (final r in _objects(artist, 'relations')) {
    final type = _text(r['type']);
    final url = _text(_object(r, 'url')?['resource']);
    if (url == null) continue;
    if (type == 'official homepage') {
      social.addOfficial(url);
    } else if (const {
      'social network',
      'youtube',
      'video channel',
      'myspace',
      'soundcloud',
      'bandcamp',
    }.contains(type)) {
      social.add(url);
    }
  }
  social.addWikidata(wikidata);
  final life = _object(artist, 'life-span');
  final genres = [..._objects(artist, 'genres')]
    ..sort(
      (a, b) =>
          ((b['count'] as num?) ?? 0).compareTo((a['count'] as num?) ?? 0),
    );
  return ArtistInfo(
    musicBrainzId: artist['id'] as String,
    name: _text(artist['name']) ?? '',
    kind: _text(artist['type']),
    area: _text(_object(artist, 'area')?['name']) ?? _text(artist['country']),
    begin: _text(life?['begin']),
    end: _text(life?['end']),
    genres: genres
        .map((g) => _text(g['name']))
        .whereType<String>()
        .toSet()
        .take(6)
        .toList(),
    members: {
      for (final r in _objects(artist, 'relations'))
        if (r['type'] == 'member of band' &&
            r['direction'] == 'backward' &&
            r['ended'] != true)
          ?_text(_object(r, 'artist')?['name']),
    }.take(24).toList(),
    biography: biography,
    wikipediaUrl: wikipediaUrl,
    wikipediaLanguage: wikipediaLanguage,
    portrait: portrait,
    social: social.build(),
    references: artistReferences(artist, wikipediaUrl: wikipediaUrl),
  );
}
