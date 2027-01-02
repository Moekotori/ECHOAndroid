import 'transport.dart';

typedef LinkOutputDevice = ({
  String id,
  String name,
  String? mode,
  bool isDefault,
});

class LinkOutputList {
  LinkOutputList._(Map<String, dynamic> json)
    : target = json['target'] as String,
      selectedId = json['selectedId'] as String,
      devices = List.unmodifiable([
        for (final row in (json['devices'] as List).cast<Map>().take(128))
          (
            id: row['id'] as String,
            name: row['name'] as String,
            mode: row['mode'] as String?,
            isDefault: row['isDefault'] == true,
          ),
      ]);

  final String target, selectedId;
  final List<LinkOutputDevice> devices;
}

class LinkOutputs {
  LinkOutputs(this._transport, this._available);

  final LinkTransport _transport;
  final bool Function() _available;
  static const _path = '/echo-link/v2/outputs';

  void _check() {
    if (!_available()) {
      throw const LinkException('电脑输出不可用', code: 'output_unavailable');
    }
  }

  Future<LinkOutputList> read({Future<void>? abort}) async {
    _check();
    return LinkOutputList._(
      await _transport.json(
        'GET',
        _path,
        abort: abort,
        timeout: const Duration(seconds: 10),
        maxBytes: 512 * 1024,
      ),
    );
  }

  /// A lost acknowledgement must never replay a device change.
  Future<void> select(String target, String id, {Future<void>? abort}) async {
    _check();
    final result = await _transport.json(
      'PUT',
      _path,
      body: {'target': target, 'id': id},
      abort: abort,
      timeout: const Duration(seconds: 26),
      maxBytes: 4096,
    );
    if (result['selectedId'] != id || result['target'] is! String) {
      throw const LinkException('电脑未确认输出设备', code: 'output_changed');
    }
  }
}
