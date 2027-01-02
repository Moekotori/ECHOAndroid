import 'transport.dart';

/// Portable collection and listening state exchanged with a paired player.
class LinkCollectionSync {
  LinkCollectionSync(this._transport);

  final LinkTransport _transport;

  Future<Map<String, dynamic>> collections({bool Function()? isCurrent}) async {
    final all = <Object?>[];
    final seen = <String>{};
    String? after;
    do {
      final page = await _transport.json(
        'GET',
        '/echo-link/v1/library/sync/collections',
        query: after == null ? null : {'after': after},
      );
      if (isCurrent?.call() == false) {
        throw const LinkException('Session changed');
      }
      all.addAll(page['collections'] as List);
      after = page['nextAfter'] as String?;
      // New servers explicitly end pagination with null. Older versions silently
      // stop at 500 playlists and never include the cursor field.
      if (after == null) {
        return {
          ...page,
          'collections': all,
          if (seen.isEmpty &&
              !page.containsKey('nextAfter') &&
              all
                      .whereType<Map>()
                      .where((row) => row['key'] != 'favorites')
                      .length >=
                  500)
            'mayBeTruncated': true,
        };
      }
      if (after.isEmpty || !seen.add(after) || seen.length > 200) {
        throw const LinkException('Invalid collection cursor');
      }
    } while (true);
  }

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

  Future<Map<String, dynamic>> personal() => _transport.json(
    'GET',
    '/echo-link/v1/personal-state',
    timeout: LinkTransport.commandTimeout,
  );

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
