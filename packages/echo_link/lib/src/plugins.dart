import 'transport.dart';

class LinkPlugin {
  LinkPlugin._(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      version = json['version'] as String,
      approved = json['approved'] == true,
      enabled = json['enabled'] as bool,
      busy = json['busy'] != false;

  final String id, title, version;
  final bool approved, enabled, busy;
  bool get canChange => approved && !busy;
}

class LinkPlugins {
  LinkPlugins(this._transport, this._available);
  final LinkTransport _transport;
  final bool Function() _available;
  static const _path = '/echo-link/v2/plugins';

  void _check() {
    if (!_available()) {
      throw const LinkException('电脑插件不可用', code: 'plugin_host_unavailable');
    }
  }

  Future<List<LinkPlugin>> read({Future<void>? abort}) async {
    _check();
    final json = await _transport.json('GET', _path, abort: abort);
    if (json['plugins'] case final List rows) {
      return List.unmodifiable(
        rows.cast<Map<String, dynamic>>().map(LinkPlugin._),
      );
    }
    throw const FormatException('Invalid plugin list');
  }

  /// Accepted means the desktop scheduled the change. Read back the actual state.
  Future<void> setEnabled(
    LinkPlugin plugin,
    bool enabled, {
    Future<void>? abort,
  }) async {
    _check();
    if (!plugin.canChange) {
      throw LinkException(
        '无法切换此插件',
        code: plugin.approved ? 'plugin_busy' : 'plugin_not_approved',
      );
    }
    final reply = await _transport.json(
      'PUT',
      _path,
      body: {'id': plugin.id, 'enabled': enabled},
      abort: abort,
    );
    if (reply['accepted'] != true) throw const LinkException('电脑未确认插件请求');
  }
}
