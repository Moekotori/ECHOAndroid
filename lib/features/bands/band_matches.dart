import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../artist_info/artist_info.dart';
import '../artist_info/artist_info_client.dart';
import '../settings/settings_store.dart';
import 'band_directory.dart';

/// Local-only decisions. They do not enter device sync, tag writes or another
/// library's settings. The online switch is never enabled by visiting a page.
class BandMatches extends ChangeNotifier {
  BandMatches(this._store);
  final SettingsStore _store;

  static BandMatches? _instance;
  static Future<BandMatches>? _pending;
  static Future<BandMatches> load() {
    final matches = _instance;
    if (matches != null) return Future.value(matches);
    return _pending ??= _open().whenComplete(() => _pending = null);
  }

  static Future<BandMatches> _open() async {
    final state = BandMatches(
      await FileSettingsStore.open(fileName: 'bands.json'),
    );
    await state.restore();
    return _instance = state;
  }

  bool _online = false;
  bool get online => _online;
  final _choices = <String, bool>{};
  final _verified = <String, Map<String, dynamic>>{};
  final _keys = <String, String>{};
  final _retry = <String, (int, int)>{};
  Future<void> _saving = Future.value();
  // Set only while listeners handle a new match. Manual edits or eviction
  // invalidate the full wall, an automatic addition needs one indexed probe.
  Band? _addition;
  Band? get addition => _addition;

  Future<void> restore() async {
    final values = await _store.load();
    _online = values['online'] == true;
    for (final entry in values.entries) {
      if (entry.key.startsWith('choice:') && entry.value is bool) {
        final name = entry.key.substring(7);
        _keys[bandCreditKey(name)] = name;
        _choices[name] = entry.value as bool;
      }
      if (entry.key.startsWith('match:') && entry.value is String) {
        try {
          final data =
              jsonDecode(entry.value as String) as Map<String, dynamic>;
          final band = Band.extra(entry.key.substring(6), facts: data);
          if (band.mbid != null) {
            _keys[band.key] = band.name;
            _verified[band.name] = data;
          }
        } on Object {
          // Invalid cached facts must not erase a user's manual choices.
        }
      }
    }
  }

  Future<void> _save({Band? addition}) {
    _addition = addition;
    notifyListeners();
    _addition = null;
    final write = _saving.then(
      (_) => _store.save({
        'online': online,
        for (final entry in _choices.entries)
          'choice:${entry.key}': entry.value,
        for (final entry in _verified.entries)
          'match:${entry.key}': jsonEncode(entry.value),
      }),
    );
    _saving = write.catchError((Object _) {});
    return write;
  }

  Future<void> enable(bool value) {
    _online = value;
    return _save();
  }

  bool? choice(String artist) => _choices[_keys[bandCreditKey(artist)]];
  Band? resolve(BandDirectory directory, String artist) {
    final standard = directory.identify(artist);
    final name = standard?.name ?? artist;
    final decision = choice(name);
    if (decision == false) return null;
    if (standard != null) return standard;
    final verified = _verified[_keys[bandCreditKey(name)]];
    return verified != null || decision == true
        ? Band.extra(artist, facts: verified)
        : null;
  }

  Iterable<Band> extras(BandDirectory directory) sync* {
    final seen = <String>{};
    for (final name in [..._choices.keys, ..._verified.keys]) {
      if (directory.identify(name) != null || !seen.add(bandCreditKey(name))) {
        continue;
      }
      final band = resolve(directory, name);
      if (band != null) yield band;
    }
  }

  Future<void> choose(String name, bool? value) {
    final key = bandCreditKey(name);
    final original = _keys[key] ?? name;
    _choices.remove(original);
    if (value != null) {
      _keys[key] = original;
      _choices[original] = value;
    }
    if (value == null) {
      _verified.remove(original);
      _keys.remove(key);
      _retry.remove(key);
    }
    return _save();
  }

  bool eligible(BandDirectory directory, String name, int count) {
    final key = bandKey(name);
    final previous = _retry[key];
    if (!online ||
        key.runes.length < 2 ||
        name.length > 192 ||
        RegExp(r'[/\\@:\x00-\x1f]').hasMatch(name) ||
        const {
          'unknown',
          'unknownartist',
          '群星',
          '未知艺术家',
          'variousartists',
          'va',
        }.contains(key) ||
        directory.hasIdentity(name) ||
        directory.related(name).isNotEmpty ||
        _keys.containsKey(key)) {
      return false;
    }
    return previous == null ||
        previous.$1 != count ||
        previous.$2 < DateTime.now().millisecondsSinceEpoch;
  }

  Future<void> record(
    String name,
    int count,
    Map<String, dynamic>? result,
  ) async {
    if (!online || choice(name) != null) return;
    if (_retry.length >= 4096) _retry.remove(_retry.keys.first);
    _retry[bandKey(name)] = (
      count,
      DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch,
    );
    if (result == null) return;
    final evict = _verified.length >= 512;
    if (evict) {
      final expired = _verified.keys.first;
      _verified.remove(expired);
      if (!_choices.containsKey(expired)) _keys.remove(bandKey(expired));
    }
    _keys[bandKey(name)] = name;
    _verified[name] = result;
    await _save(addition: evict ? null : Band.extra(name, facts: result));
  }
}

String _exact(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

bool _matchesName(Map artist, String name) => [
  artist['name'],
  for (final a in (artist['aliases'] as List? ?? const []).whereType<Map>())
    a['name'],
].whereType<String>().any((n) => _exact(n) == _exact(name));

/// Compare titles on-device. Only the artist name and the confirmed public
/// artist identifier are included in the two MusicBrainz requests.
Future<Map<String, dynamic>?> recognizeBand(
  ArtistInfoClient client,
  String name,
  Iterable<String> albums, {
  required bool Function() active,
}) async {
  final titles = albums
      .map(_exact)
      .where(
        (title) =>
            title.runes.length >= 3 &&
            !const {
              'greatest hits',
              'best of',
              'live',
              'single',
              'unknown album',
              '精选',
              '未知专辑',
            }.contains(title),
      )
      .toSet();
  if (titles.isEmpty || !active()) return null;
  final search = await client.musicBrainz('artist/', {
    'query': 'artist:${luceneQuote(name)} OR alias:${luceneQuote(name)}',
    'limit': '25',
  });
  if (!active()) return null;
  final candidates = artistCandidates(
    search,
    name,
  ).where((a) => _matchesName(a, name)).toList();
  if (candidates.length != 1 || candidates.single['type'] != 'Group') {
    return null;
  }
  final id = candidates.single['id'] as String;
  final artist = await client.musicBrainz('artist/$id', {
    'inc': 'aliases+release-groups+artist-rels',
  });
  if (!active() ||
      artist['type'] != 'Group' ||
      artist['id'] != id ||
      !_matchesName(artist, name) ||
      !(artist['release-groups'] as List? ?? const []).whereType<Map>().any(
        (r) =>
            r['title'] is String &&
            titles.contains(_exact(r['title'] as String)),
      )) {
    return null;
  }
  final members = <String, bool>{};
  for (final row
      in (artist['relations'] as List? ?? const []).whereType<Map>()) {
    if (row case {
      'type': 'member of band',
      'direction': 'backward',
      'artist': {'type': 'Person', 'name': final String member},
    }) {
      if (member.isNotEmpty && member.length <= 192 && members.length < 48) {
        members[member] = (members[member] ?? true) && row['ended'] == true;
      }
    }
  }
  return {
    'mb': id,
    'source': 'https://musicbrainz.org/artist/$id',
    'aliases':
        [
              artist['name'],
              for (final alias
                  in (artist['aliases'] as List? ?? const []).whereType<Map>())
                alias['name'],
            ]
            .whereType<String>()
            .where((n) => n.length <= 192 && n != name)
            .toSet()
            .take(12)
            .toList(),
    'members': [
      for (final m in members.entries) {'name': m.key, 'former': m.value},
    ],
  };
}
