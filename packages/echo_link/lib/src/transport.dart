import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;

import 'connection.dart';

class LinkException implements Exception {
  const LinkException(this.message, {this.status, this.code});

  final String message;
  final int? status;
  final String? code;
  bool get authorizationRejected => status == 401 || status == 403;

  @override
  String toString() => message;
}

class LinkTransport {
  LinkTransport(
    this.target, {
    http.Client? client,
    this.credentials,
    required this.clientName,
    this.platform,
  }) : _http = client ?? _createClient();

  final LinkTarget target;
  final LinkCredentialStore? credentials;
  final String clientName;
  final String? platform;
  final http.Client _http;
  Future<LinkAuthorization>? _initializing;
  LinkCredential? _credential;
  bool _saved = false;
  bool credentialSaveFailed = false;
  bool _closed = false;
  int activeZone = 1;
  int _zoneGeneration = 0;

  void selectZone(int zone) {
    activeZone = zone;
    _zoneGeneration++;
  }

  static final _zonePath = RegExp(
    r'^/echo-link/v[12]/(status|queue|dsp|outputs|plugins|personal-state|playback/command|actions/playback|events(/ticket)?|artwork/current|big-screen/lyrics)$',
  );

  static const readTimeout = Duration(seconds: 6);
  static const commandTimeout = Duration(seconds: 20);
  static const _maxJsonBytes = 2 * 1024 * 1024;

  static http.Client _createClient() {
    // IOClient 在 openUrl 返回后才监听 abortTrigger，建连本身也要有截止时间。
    if (const bool.fromEnvironment('dart.library.io')) {
      return IOClient(HttpClient()..connectionTimeout = readTimeout);
    }
    return http.Client();
  }

  bool get canRetryAuthorization =>
      target.pairingId == null || _credential != null;

  Future<LinkAuthorization> authorize() =>
      _initializing ??= _authorize().onError<Object>((error, stackTrace) {
        // Loading an existing credential can be retried without exchanging a
        // single-use pairing link again.
        if (target.useSavedCredential) _initializing = null;
        Error.throwWithStackTrace(error, stackTrace);
      });

  Future<LinkAuthorization> _authorize() async {
    if (target.previousOrigin case final previous?) {
      const mismatch = LinkException('请重新配对此设备', code: 'identity_mismatch');
      if ((previous.scheme == 'https' && target.origin.scheme != 'https') ||
          target.expectedDeviceId?.isNotEmpty != true) {
        throw mismatch;
      }
      final identity = await _json(
        'GET',
        '/echo-link/v2/identity',
        authenticated: false,
        headers: {'X-ECHO-Link-Version': '1'},
      );
      if (identity['apiVersion'] != 2 ||
          identity['direct'] != true ||
          identity['deviceId'] != target.expectedDeviceId ||
          identity['role'] !=
              (target.roleHint == LinkRole.player ? 'player' : 'bridge')) {
        throw mismatch;
      }
    }
    if (target.useSavedCredential) {
      _credential = await credentials?.load(
        target.previousOrigin ?? target.origin,
      );
      if (_credential == null) {
        throw const LinkException(
          '找不到此地址的配对凭据，请重新配对',
          code: 'credential_missing',
        );
      }
    } else if (target.token case final token?) {
      _credential = LinkCredential(
        token: token,
        authorization: LinkAuthorization.legacy,
      );
    } else if (target.pairingId != null) {
      final grant = await _json(
        'POST',
        '/echo-link/v2/pair',
        authenticated: false,
        body: {
          'pairingId': target.pairingId,
          'secret': target.secret,
          'clientName': clientName,
          if (platform != null) 'platform': platform,
        },
      );
      if (grant case {
        'apiVersion': 2,
        'clientId': String clientId,
        'accessToken': String token,
      } when clientId.isNotEmpty && token.isNotEmpty) {
        _credential = LinkCredential(
          token: token,
          authorization: LinkAuthorization.paired,
          clientId: clientId,
        );
        await remember();
      } else {
        throw const LinkException('配对响应缺少凭据');
      }
    }
    _ensureOpen();
    return _credential?.authorization ?? LinkAuthorization.direct;
  }

  Future<bool> commitRelocation(bool Function() current) async {
    final store = credentials;
    final credential = _credential;
    if (!target.useSavedCredential) return current();
    if (store == null ||
        credential == null ||
        target.previousOrigin == null ||
        await store.load(target.origin) != null ||
        !current()) {
      return false;
    }
    await store.save(target.origin, credential);
    if (current()) return true;
    // A different device may have completed pairing while the store was busy.
    if ((await store.load(target.origin))?.token == credential.token) {
      await store.remove(target.origin);
    }
    return false;
  }

  Future<void> remember() async {
    final store = credentials;
    final credential = _credential;
    if (_saved ||
        target.useSavedCredential ||
        store == null ||
        credential == null) {
      return;
    }
    try {
      await store.save(target.origin, credential);
      _saved = true;
      credentialSaveFailed = false;
    } on Exception {
      // The consumed pairing link cannot be exchanged a second time.
      credentialSaveFailed = true;
    }
  }

  Uri endpoint(String path, [Map<String, String>? query]) {
    if (activeZone != 1 && _zonePath.hasMatch(path)) {
      query = {'zone': '$activeZone', ...?query};
    }
    return target.origin.resolve(path).replace(queryParameters: query);
  }

  /// GPUI can advertise a different hostname for a media grant. Use the
  /// current session origin and the opaque, IP-bound grant path.
  Uri mediaGrant(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        !RegExp(r'^/echo-link/media/[A-Za-z0-9_-]+$').hasMatch(uri.path) ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Echo Link 返回了无效的媒体地址');
    }
    return endpoint(uri.path);
  }

  Future<Map<String, dynamic>> json(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Map<String, String>? headers,
    bool allowNoContent = false,
    int maxBytes = _maxJsonBytes,
    Duration timeout = readTimeout,
    Future<void>? abort,
  }) async {
    final generation = _zoneGeneration;
    void checkZone() {
      if (generation != _zoneGeneration && _zonePath.hasMatch(path)) {
        throw const LinkException('播放区已切换', code: 'zone_changed');
      }
    }

    await authorize();
    checkZone();
    final result = await _json(
      method,
      path,
      query: query,
      body: body,
      headers: headers,
      allowNoContent: allowNoContent,
      maxBytes: maxBytes,
      timeout: timeout,
      abort: abort,
    );
    checkZone();
    return result;
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Map<String, String>? headers,
    bool authenticated = true,
    bool allowNoContent = false,
    int maxBytes = _maxJsonBytes,
    Duration timeout = readTimeout,
    Future<void>? abort,
  }) async {
    final cancel = Completer<void>();
    final request = http.AbortableRequest(
      method,
      endpoint(path, query),
      abortTrigger: abort == null
          ? cancel.future
          : Future.any([cancel.future, abort]),
    );
    prepare(request, authenticated: authenticated);
    if (headers != null) request.headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }
    Future<Map<String, dynamic>> exchange() async => readJson(
      await send(request),
      allowNoContent: allowNoContent,
      maxBytes: maxBytes,
    );

    try {
      return await exchange().timeout(
        timeout,
        onTimeout: () => throw const LinkException('连接电脑超时'),
      );
    } finally {
      cancel.complete();
    }
  }

  void prepare(http.BaseRequest request, {bool authenticated = true}) {
    request.followRedirects = false;
    if (!authenticated) return;
    request.headers['X-ECHO-Link-Version'] = '1';
    if (_credential case final grant?) {
      request.headers['Authorization'] = 'Bearer ${grant.token}';
    } else {
      request.headers['X-ECHO-Link-Direct'] = '1';
    }
  }

  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _ensureOpen();
    try {
      return await _http.send(request);
    } on http.ClientException {
      // ClientException can include the request URL, including an event ticket.
      throw const LinkException('无法连接电脑，请确认网络和 PC 的 Echo Link 开关');
    }
  }

  Future<Map<String, dynamic>> readJson(
    http.StreamedResponse response, {
    bool allowNoContent = false,
    int maxBytes = _maxJsonBytes,
  }) async {
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const LinkException('电脑响应过大');
        }
        bytes.add(chunk);
      }
    } on http.ClientException {
      throw const LinkException('读取电脑响应失败');
    }
    final data = bytes.takeBytes();
    Object? json;
    try {
      json = jsonDecode(utf8.decode(data));
    } on FormatException {
      // Treat a non-JSON proxy response as an HTTP error when appropriate.
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw responseError(response.statusCode, json);
    }
    _ensureOpen();
    if (allowNoContent && response.statusCode == 204 && data.isEmpty) return {};
    if (json is Map<String, dynamic>) return json;
    throw const FormatException('电脑响应格式异常');
  }

  LinkException responseError(int status, [Object? body]) {
    final wireError = body is Map ? body['error'] : null;
    final code = wireError is Map ? wireError['code'] : wireError;
    return LinkException(
      switch (status) {
        401 => '电脑拒绝授权，请重新配对',
        403 => '电脑拒绝此操作，请检查 Echo Link 授权和访问范围',
        _ => 'Echo Link 请求失败（HTTP $status）',
      },
      status: status,
      code: code is String && RegExp(r'^[a-z0-9_]{1,100}$').hasMatch(code)
          ? code
          : null,
    );
  }

  void _ensureOpen() {
    if (_closed) throw const LinkException('Echo Link 会话已关闭');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _http.close();
  }
}
