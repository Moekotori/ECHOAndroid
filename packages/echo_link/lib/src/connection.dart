enum LinkRole { player, libraryOnly }

enum LinkAuthorization { direct, legacy, paired }

class LinkCredential {
  const LinkCredential({
    required this.token,
    required this.authorization,
    this.clientId,
  });

  final String token;
  final LinkAuthorization authorization;
  final String? clientId;
}

abstract interface class LinkCredentialStore {
  Future<LinkCredential?> load(Uri origin);
  Future<void> save(Uri origin, LinkCredential credential);
  Future<void> remove(Uri origin);
}

class LinkTarget {
  LinkTarget._(
    this.origin, {
    this.token,
    this.pairingId,
    this.secret,
    this.roleHint,
    this.useSavedCredential = false,
    this.previousOrigin,
    this.expectedDeviceId,
  });
  final Uri origin;
  final String? token;
  final String? pairingId;
  final String? secret;
  final LinkRole? roleHint;
  final bool useSavedCredential;
  final Uri? previousOrigin;
  final String? expectedDeviceId;

  /// Only the discovery candidate changes. The saved grant stays at its
  /// original address until identity and authenticated status both agree.
  factory LinkTarget.relocated(
    Uri origin, {
    required Uri previous,
    required String deviceId,
    required LinkRole role,
    required bool paired,
  }) => LinkTarget._(
    LinkTarget.parse(origin.toString()).origin,
    previousOrigin: previous,
    expectedDeviceId: deviceId,
    roleHint: role,
    useSavedCredential: paired,
  );

  /// Explicitly reconnect at the original saved origin.
  factory LinkTarget.saved(Uri origin) => LinkTarget._(
    LinkTarget.parse(origin.toString()).origin,
    useSavedCredential: true,
  );

  factory LinkTarget.discovered(Uri origin, LinkRole role) =>
      LinkTarget._(LinkTarget.parse(origin.toString()).origin, roleHint: role);

  factory LinkTarget.parse(String input) {
    final value = input.trim();
    const invalid = FormatException('请输入电脑地址或完整的 Echo Link 配对链接');
    if (value.isEmpty || value.length > 8192) throw invalid;
    var uri = Uri.parse(value.contains('://') ? value : 'http://$value');
    Uri? webOrigin;
    if (uri.hasFragment && uri.fragment.startsWith('pair=')) {
      if (!['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw invalid;
      }
      webOrigin = Uri.parse(uri.origin);
      final link = Uri.splitQueryString(uri.fragment)['pair'];
      if (link == null || !link.startsWith('echo://pair?')) throw invalid;
      uri = Uri.parse(link);
    }
    if (uri.scheme == 'echo' && uri.host == 'pair') {
      final fields = uri.queryParameters;
      final scheme = fields['scheme'] ?? 'http';
      final host = fields['host'] ?? '';
      final port = int.tryParse(fields['port'] ?? '26789');
      if (!['http', 'https'].contains(scheme) ||
          host.isEmpty ||
          host.contains(RegExp(r'[\s/@?#]')) ||
          port == null ||
          port < 1 ||
          port > 65535) {
        throw invalid;
      }
      final origin = Uri(scheme: scheme, host: host, port: port);
      if (webOrigin != null && webOrigin != origin) throw invalid;
      final token = fields['token'];
      if (token != null && token.isNotEmpty) {
        return LinkTarget._(origin, token: token);
      }
      final id = fields['pairingId'];
      final secret = fields['secret'];
      if (id == null || id.isEmpty || secret == null || secret.isEmpty) {
        throw invalid;
      }
      return LinkTarget._(origin, pairingId: id, secret: secret);
    }
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw invalid;
    }
    final port = uri.hasPort || value.contains('://') ? uri.port : 26789;
    if (port < 1 || port > 65535) throw invalid;
    return LinkTarget._(Uri(scheme: uri.scheme, host: uri.host, port: port));
  }
}
