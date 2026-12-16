import 'transport.dart';

/// Portable collection and listening state exchanged with a paired player.
class LinkCollectionSync {
  LinkCollectionSync(this._transport);

  final LinkTransport _transport;

  Future<Map<String, dynamic>> collections() =>
      _transport.json('GET', '/echo-link/v1/library/sync/collections');

  Future<Map<String, dynamic>> snapshot(String key) => _transport.json(
    'GET',
    '/echo-link/v1/library/sync2/state',
    query: {'key': key},
    maxBytes: 32 * 1024 * 1024,
    timeout: LinkTransport.commandTimeout,
  );

  Future<Map<String, dynamic>> replace(
    String revision,
    Map<String, dynamic> desired,
  ) => _transport.json(
    'POST',
    '/echo-link/v1/library/sync2/replace',
    body: {'version': 2, 'expectedRevision': revision, 'desired': desired},
    timeout: LinkTransport.commandTimeout,
  );

  Future<Map<String, dynamic>> tracks(String key, int offset) =>
      _transport.json(
        'GET',
        '/echo-link/v1/library/sync/tracks',
        query: {'key': key, 'offset': '$offset'},
      );

  Future<Map<String, dynamic>> merge(Map<String, dynamic> batch) =>
      _transport.json(
        'POST',
        '/echo-link/v1/library/sync/merge',
        body: {'version': 1, ...batch},
        timeout: LinkTransport.commandTimeout,
      );

  Future<Map<String, dynamic>> personal() =>
      _transport.json('GET', '/echo-link/v1/personal-state');

  Future<Map<String, dynamic>> importPersonal(
    String revision,
    Map<String, dynamic> state,
  ) => _transport.json(
    'POST',
    '/echo-link/v1/personal-state',
    body: {
      'version': 1,
      'expectedRevision': revision,
      'state': {...state, 'resume': null},
    },
    timeout: LinkTransport.commandTimeout,
  );
}
