import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Wire labels and category order match the desktop ensemble browser.
const bandCategories = [
  '华语乐队',
  '日系乐队',
  '日本女子乐队',
  '欧美乐队',
  '古典乐团',
  '前卫摇滚',
  'K-pop',
  '其他企划',
];
const extraBands = '更多乐队';
// These exact title-case credits belong to unrelated artists on desktop.
const bandConflicts = ['Kara', 'Trident', 'Bleach'];

String bandCreditKey(String name) =>
    bandConflicts.contains(name.trim()) ? 'case:${name.trim()}' : bandKey(name);

List<String>? conflictsFor(List<String>? names) {
  if (names == null) return null;
  final keys = names.map(bandKey).toSet();
  return bandConflicts.any((n) => keys.contains(bandKey(n)))
      ? bandConflicts
      : null;
}

final _width = RegExp('[！-～]');
final _separators = RegExp(r"[\s._・·’'‐\u200b\ufeff-]");
String _narrow(String s) => s.replaceAllMapped(
  _width,
  (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
);

/// +, & and ! are significant in band names. Keep artist and search keys separate.
String bandKey(String text) =>
    _narrow(text).toLowerCase().replaceAll(_separators, '');

typedef _Json = Map<String, dynamic>;
List<String> _names(dynamic values) =>
    (values as List? ?? const []).cast<String>();
Iterable<_Json> _rows(dynamic values) =>
    (values as List? ?? const []).cast<_Json>();

class BandMember {
  BandMember(Map<String, dynamic> row)
    : name = row['name'] as String,
      id = row['id'] as String?,
      aliases = _names(row['aliases']),
      character = row['character'] as String?,
      characterAliases = _names(row['characterAliases']),
      role = row['role'] as String?,
      instrument = row['instrument'] as String?,
      years = row['years'] as String?,
      former = row['former'] == true,
      touring = row['live'] == true,
      profile = row['profile'] == true;

  final String name;
  final String? id, role, instrument, years, character;
  final List<String> aliases, characterAliases;
  final bool former, touring, profile;

  Iterable<(int, int?)> get terms sync* {
    for (final span in years?.split('·') ?? const <String>[]) {
      final range = span.trim().split(RegExp('[–—-]'));
      final from = int.tryParse(range.first.trim());
      if (from == null || from < 1800 || from > 2200) continue;
      final to = range.length == 1 ? from : int.tryParse(range.last.trim());
      yield (from, to);
    }
  }

  bool activeIn(int year) => terms.any(
    (span) => span.$1 <= year && (span.$2 == null || year <= span.$2!),
  );
}

class Band {
  Band.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['name'] as String,
      aliases = _names(row['aliases']),
      category = row['category'] as String,
      city = row['city'] as String?,
      source = row['source'] as String?,
      mbid = row['mb'] as String?,
      ambiguous = row['ambiguous'] == true,
      accounts = _names(row['accounts']),
      projects = [
        for (final p in row['projects'] as List? ?? const []) _names(p),
      ],
      members = _rows(row['members']).map(BandMember.new).toList(),
      parts = [
        for (final p in _rows(row['parts']))
          (
            role: p['role'] as String,
            aliases: _names(p['aliases']),
            actor: p['actor'] as String,
            singer: p['singer'] as String,
            series: p['series'] as String,
          ),
      ],
      sessions = [
        for (final s in _rows(row['sessions']))
          (
            album: s['album'] as String,
            source: s['source'] as String,
            credits: [
              for (final c in s['credits'] as List)
                (c[0] as String, c[1] as String),
            ],
          ),
      ];

  factory Band.extra(String name, {Map<String, dynamic>? facts}) =>
      Band.fromJson({
        ...?facts,
        'id': 'extra:$name',
        'name': name,
        'category': extraBands,
      });

  final String id, name, category;
  final List<String> aliases, accounts;
  final String? city, source, mbid;
  final bool ambiguous;
  final List<BandMember> members;
  final List<List<String>> projects;
  final List<
    ({
      String role,
      String actor,
      String singer,
      String series,
      List<String> aliases,
    })
  >
  parts;
  final List<({String album, String source, List<(String, String)> credits})>
  sessions;
  late final key = bandKey(name);
  late final int touring = members.where((m) => m.touring).length;
  late final int former = members.where((m) => !m.touring && m.former).length;

  /// Search normally returns the canonical person or character. Combined
  /// voice credits can also carry a translated name or a different spelling.
  BandMember? memberForLabel(String? label) {
    if (label == null) return null;
    final key = bandKey(label);
    if (key.isEmpty) return null;
    for (final member in members) {
      if (member.name == label || member.character == label) return member;
    }
    for (final member in members) {
      if ([
        member.name,
        ?member.character,
        ...member.aliases,
        ...member.characterAliases,
      ].any((name) => bandKey(name) == key)) {
        return member;
      }
    }
    return null;
  }

  late final List<int> years = () {
    final all = <int>{};
    for (final member in members) {
      for (final (from, to) in member.terms) {
        final end = (to ?? DateTime.now().year).clamp(from, 2200);
        for (int y = from; y <= end; y++) {
          all.add(y);
        }
      }
    }
    return all.toList()..sort((a, b) => b.compareTo(a));
  }();
}

typedef BandHit = ({Band band, String? matched});
typedef _Index = Map<String, String>;

class BandDirectory {
  BandDirectory(this.bands) {
    final people = <String, Set<String>>{};
    // Shared IDs allow a musician's other credited names, never just a
    // coincidental spelling, to connect different lineups.
    for (final band in bands) {
      for (final name in [band.name, ...band.aliases]) {
        final key = bandKey(name);
        if (key.runes.length < 2) continue;
        _identities.update(
          key,
          (old) => old == band ? old : null,
          ifAbsent: () => band,
        );
      }
      for (final m in band.members) {
        if (m.id case final id? when id.isNotEmpty) {
          (people[id] ??= <String>{}).addAll([m.name, ...m.aliases]);
          (_performances[id] ??= {}).add(band);
        }
      }
    }
    for (final band in bands) {
      final keys = <String, String>{};
      _credits[band] = [
        for (final name in [band.name, ...band.aliases])
          if (identify(name) == band) name,
      ];
      _byName[band.name] = band;
      for (final name in [band.name, ...band.aliases]) {
        keys[bandKey(name)] = name;
      }
      for (final m in band.members) {
        for (final name in [m.name, ...m.aliases, ...?people[m.id]]) {
          _person(keys, name, m.name, band, id: m.id);
        }
        if (m.character case final character?) {
          for (final name in [character, ...m.characterAliases]) {
            _person(keys, name, character, band);
          }
          final actors = [m.name, ...m.aliases];
          for (final role in [character, ...m.characterAliases]) {
            _voices.putIfAbsent(bandKey(role), () => {}).addAll({
              for (final actor in actors) bandKey(actor): band,
            });
          }
        }
      }
      for (final part in band.parts) {
        for (final name in [
          part.actor,
          part.singer,
          part.role,
          ...part.aliases,
        ]) {
          _person(keys, name, name, band);
        }
        for (final name in [part.role, ...part.aliases]) {
          (_voices[bandKey(name)] ??= {})[bandKey(part.actor)] = band;
        }
        keys[bandKey(part.series)] = part.series;
      }
      for (final project in band.projects) {
        for (final name in project) {
          keys[bandKey(name)] = name;
        }
      }
      _index[band] = keys;
    }
    bands.sort((a, b) => a.key.compareTo(b.key));
  }

  static BandDirectory? _instance;
  static Future<BandDirectory>? _pending;
  static Future<BandDirectory> load() {
    final directory = _instance;
    if (directory != null) return Future.value(directory);
    return _pending ??= _load();
  }

  static Future<BandDirectory> _load() async {
    try {
      final data = await rootBundle.loadString('assets/bands/directory.json');
      final directory = await compute(
        parse,
        data,
        debugLabel: 'ECHO band directory',
      );
      _instance = directory;
      return directory;
    } finally {
      _pending = null;
    }
  }

  static BandDirectory parse(String json) => BandDirectory([
    for (final row in _rows(jsonDecode(json))) Band.fromJson(row),
  ]);

  final List<Band> bands;
  final _credits = <Band, List<String>>{};
  final _byName = <String, Band>{};
  final _identities = <String, Band?>{};
  final _performances = <String, Set<Band>>{};
  final _identifiers = <String, String?>{};
  final _membership = <String, Set<Band>>{};
  final _voices = <String, Map<String, Band>>{};
  final _index = <Band, _Index>{};

  void _person(
    _Index keys,
    String name,
    String label,
    Band band, {
    String? id,
  }) {
    final key = bandKey(name);
    if (key.isEmpty) return;
    keys.putIfAbsent(key, () => label);
    (_membership[key] ??= {}).add(band);
    final identity = id?.isNotEmpty == true ? id : '${band.id}:$label';
    _identifiers.update(
      key,
      (old) => old == identity ? old : null,
      ifAbsent: () => identity,
    );
  }

  Band? identify(String name) {
    if (bandConflicts.contains(name.trim())) return null;
    final key = bandKey(name);
    final band = _identities[key];
    if (band != null && band.ambiguous && band.key == key) return null;
    return band;
  }

  bool hasIdentity(String name) => _identities.containsKey(bandKey(name));
  Band? named(String name) => _byName[name] ?? identify(name);
  List<String> credits(Band band) => _credits[band] ?? [band.name];

  // Keep short and ambiguous spellings searchable without claiming a link on
  // an unrelated artist's profile. A selected member can rely on their ID.
  Iterable<Band> related(String name) {
    final key = bandKey(name);
    if (key.runes.length < 2 || _identifiers[key] == null) return const [];
    return _membership[key] ?? const [];
  }

  Iterable<Band> groupsOf(BandMember member) =>
      _performances[member.id] ?? related(member.name);

  final _pair = RegExp(
    r'^(.+?)\s*\(\s*(?:(c\s*\.?\s*v\.?|声優|声优|聲優|配音)\s*[:・]?\s*)?([^()]+)\)$',
    caseSensitive: false,
  );
  BandHit? _credit(String query) {
    BandHit? member(String bandName, String name) {
      final band = _identities[bandKey(bandName)];
      final key = bandKey(name);
      if (band == null || _membership[key]?.contains(band) != true) return null;
      return (band: band, matched: _index[band]![key]);
    }

    final pair = _pair.firstMatch(_narrow(query));
    if (pair != null) {
      if (pair[2] == null) return member(pair[3]!, pair[1]!);
      final band = _voices[bandKey(pair[1]!)]?[bandKey(pair[3]!)];
      return band == null ? null : (band: band, matched: pair[1]!.trim());
    }
    if (_identities.containsKey(bandKey(query))) return null;
    for (final split in RegExp(r'\s+').allMatches(query).take(10)) {
      final a = query.substring(0, split.start), b = query.substring(split.end);
      final hit = member(a, b) ?? member(b, a);
      if (hit != null) return hit;
    }
    return null;
  }

  /// Search only the immutable directory and the source's matched group counts.
  /// Artist membership never populates the playable artist keys.
  List<BandHit> search({
    required String query,
    required String category,
    required bool local,
    required Map<Band, int> counts,
  }) {
    final term = bandKey(query);
    final credit = term.isEmpty ? null : _credit(query.trim());
    final ranked = <({int rank, BandHit hit})>[];
    final extras = <Band>[];
    if (local) {
      for (final band in counts.keys) {
        if (band.category == extraBands) extras.add(band);
      }
    }
    for (final band in local ? counts.keys : bands) {
      if (category.isNotEmpty && category != band.category) continue;
      if (band.category == extraBands || (local && (counts[band] ?? 0) <= 0)) {
        continue;
      }
      if (credit != null) {
        if (credit.band == band) ranked.add((rank: 0, hit: credit));
        continue;
      }
      String? matched;
      var rank = 0;
      if (term.isNotEmpty) {
        final keys = _index[band]!;
        if (keys.containsKey(term)) {
          if (term != band.key) matched = keys[term];
        } else if (band.key.contains(term)) {
          rank = 1;
        } else {
          rank = 2;
          for (final entry in keys.entries) {
            if (!entry.key.contains(term)) continue;
            matched ??= entry.value;
            if (entry.key.startsWith(term)) {
              matched = entry.value;
              break;
            }
          }
          if (matched == null) continue;
        }
      }
      ranked.add((rank: rank, hit: (band: band, matched: matched)));
    }
    if (term.isNotEmpty && ranked.any((r) => r.rank == 0)) {
      ranked.removeWhere((r) => r.rank != 0);
    }
    int byCount(Band a, Band b) {
      final order = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      return order != 0 ? order : a.key.compareTo(b.key);
    }

    ranked.sort(
      (a, b) => a.rank != b.rank
          ? a.rank.compareTo(b.rank)
          : byCount(a.hit.band, b.hit.band),
    );
    return [
      for (final row in ranked) row.hit,
      if (category.isEmpty || category == extraBands)
        for (final band in extras..sort(byCount))
          if ([
            band.name,
            ...band.aliases,
            ...band.members.map((m) => m.name),
          ].any((n) => bandKey(n).contains(term)))
            (band: band, matched: null),
    ];
  }
}
