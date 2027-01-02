import 'package:flutter/services.dart';

enum SubscriptionKind { folder, pc, navidrome, plugin }

class SubscriptionSource {
  const SubscriptionSource(this.kind, this.account, this.id, this.label);
  final SubscriptionKind kind;
  final String account, id, label;
  Map<String, Object> get fields => {
    'kind': kind.name,
    'account': account,
    'sourceId': id,
    'label': label,
  };
}

class PlaylistSubscription {
  PlaylistSubscription.fromMap(Map<dynamic, dynamic> row)
    : key = row['key'] as int,
      playlistId = row['playlistId'] as String,
      playlistName = row['playlistName'] as String,
      source = SubscriptionSource(
        SubscriptionKind.values.byName(row['kind'] as String),
        row['account'] as String,
        row['sourceId'] as String,
        row['label'] as String,
      ),
      automatic = row['automatic'] == true,
      version = row['version'] as int,
      revision = row['revision'] as int,
      lastRun = row['lastRun'] as int,
      status = row['status'] as String,
      added = row['added'] as int,
      removed = row['removed'] as int,
      missed = row['missed'] as int,
      kept = row['kept'] as int;
  final SubscriptionSource source;
  final int key, version, revision, lastRun, added, removed, missed, kept;
  final String playlistId, playlistName, status;
  final bool automatic;
  Map<String, Object> get token => {
    'key': key,
    'playlistId': playlistId,
    'version': version,
    'revision': revision,
  };
}

/// Secrets and streaming URLs stay with the existing provider sessions.
class LocalSubscriptions {
  const LocalSubscriptions();
  static const _channel = MethodChannel('app.echo.platform/library');
  Future<List<PlaylistSubscription>> _call(
    String action,
    Map<String, Object> values,
  ) async => [
    for (final row
        in await _channel.invokeListMethod<Map>('playlistSubscriptions', {
              'action': action,
              ...values,
            }) ??
            const <Map>[])
      PlaylistSubscription.fromMap(row),
  ];
  Future<List<PlaylistSubscription>> list([String? id]) =>
      _call('list', {'playlistId': ?id});
  Future<List<PlaylistSubscription>> add(
    String playlistId,
    SubscriptionSource source, {
    required bool automatic,
  }) => _call('add', {
    'playlistId': playlistId,
    ...source.fields,
    'automatic': automatic,
  });
  Future<List<PlaylistSubscription>> automatic(
    PlaylistSubscription entry,
    bool value,
  ) => _call('auto', {...entry.token, 'automatic': value});
  Future<List<PlaylistSubscription>> detach(PlaylistSubscription entry) =>
      _call('detach', entry.token);
  Future<List<PlaylistSubscription>> failure(PlaylistSubscription entry) =>
      _call('failure', entry.token);
  Future<List<String?>> match(List<Map<String, Object>> tracks) async =>
      (await _channel.invokeListMethod<String?>('playlistSubscriptions', {
        'action': 'match',
        'tracks': tracks,
      }))!;
  Future<List<PlaylistSubscription>> apply(
    PlaylistSubscription entry,
    List<String> ids, {
    required int missed,
    required bool complete,
  }) => _call('apply', {
    ...entry.token,
    'trackIds': ids,
    'missed': missed,
    'complete': complete,
  });
}
