import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'external_links.dart';
import 'link_mdns_probe.dart';

class DiscoveredLinkDevice {
  DiscoveredLinkDevice._(this.origin, this.serviceName, this.txt);

  factory DiscoveredLinkDevice.fromPlatform(Map<Object?, Object?> value) {
    return DiscoveredLinkDevice._(
      Uri(
        scheme: 'http',
        host: value['host'] as String,
        port: value['port'] as int,
      ),
      value['serviceName'] as String,
      Map.unmodifiable({
        for (final entry
            in (value['txt'] as Map).cast<String, String>().entries)
          entry.key.toLowerCase(): entry.value,
      }),
    );
  }

  final Uri origin;
  final String serviceName;
  final Map<String, String> txt;

  String get id => txt['deviceid'] ?? origin.toString();
  String get name => txt['name'] ?? serviceName;
  bool get requiresPairing => txt['direct'] != '1';
  LinkRole get role =>
      txt['role'] == 'bridge' &&
          txt['library'] == '1' &&
          txt['remotecontrol'] == '0' &&
          txt['apipath'] == '/echo-link/peer/v1'
      ? LinkRole.libraryOnly
      : LinkRole.player;
  LinkTarget get target => LinkTarget.discovered(origin, role);
}

/// 合并系统发现与直接查询的结果，同一台电脑（deviceId，缺省为地址）只留一条。
///
/// 有直接查询时，系统发现报错不终止搜索；两路都结束才结束。
@visibleForTesting
Stream<List<DiscoveredLinkDevice>> mergeLinkDiscovery(
  Stream<List<Map<Object?, Object?>>> native,
  Stream<List<Map<String, Object?>>>? probe,
) {
  var fromNative = const <Map<Object?, Object?>>[];
  var fromProbe = const <Map<Object?, Object?>>[];
  final subscriptions = <StreamSubscription<Object?>>[];
  late final StreamController<List<DiscoveredLinkDevice>> out;
  var open = probe == null ? 1 : 2;

  void emit() {
    final merged = <String, DiscoveredLinkDevice>{};
    // NSD 可能还缓存着旧 IP、端口或另一张网卡。相同 ID 以本轮 mDNS 应答为准。
    for (final raw in [...fromNative, ...fromProbe]) {
      final DiscoveredLinkDevice device;
      try {
        device = DiscoveredLinkDevice.fromPlatform(raw);
      } on TypeError {
        continue;
      }
      merged[device.id] = device;
    }
    out.add(List.unmodifiable(merged.values));
  }

  void done() {
    if (--open == 0) unawaited(out.close());
  }

  out = StreamController<List<DiscoveredLinkDevice>>(
    onListen: () {
      subscriptions.add(
        native.listen(
          (value) {
            fromNative = value;
            emit();
          },
          onError: (Object error, StackTrace stack) {
            if (probe == null) out.addError(error, stack);
          },
          onDone: done,
        ),
      );
      if (probe != null) {
        subscriptions.add(
          probe.listen(
            (value) {
              fromProbe = value;
              emit();
            },
            onError: (Object _) {},
            onDone: done,
          ),
        );
      }
    },
    onCancel: () async {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    },
  );
  return out.stream;
}

class EchoLinkPlatform implements LinkCredentialStore {
  const EchoLinkPlatform();

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const _methods = MethodChannel('app.echo.platform/link');
  static const _discovery = EventChannel('app.echo.platform/link/discovery');
  static const _pairing = EventChannel('app.echo.platform/link/pairing');

  static final Stream<String> pairingLinks = _pairing
      .receiveBroadcastStream()
      .cast<String>();

  Future<bool> openWebPage(Uri origin, {required bool bigScreen}) {
    final page = bigScreen ? 'big-screen' : 'remote';
    final url = Uri.parse(origin.origin).resolve('/echo-link/v2/$page');
    return const ExternalLinks().open(url.toString());
  }

  static final Stream<List<Map<Object?, Object?>>> _native = _discovery
      .receiveBroadcastStream()
      .map((value) => (value as List).cast<Map<Object?, Object?>>());

  /// Subscribing starts LAN discovery. Cancel when the browser is closed.
  ///
  /// Android 同时跑系统 NSD 和 [LinkMdnsProbe]：部分机型的 NSD 解析不出结果
  /// 或直接启动失败，直接查询仍能找到电脑。iOS 发组播需额外授权，只用 Bonjour。
  static Stream<List<DiscoveredLinkDevice>> get devices {
    final probe = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? LinkMdnsProbe().devices()
        : null;
    return mergeLinkDiscovery(_native, probe);
  }

  @override
  Future<LinkCredential?> load(Uri origin) async {
    final payload = await _methods.invokeMethod<String>('load', origin.origin);
    if (payload == null) return null;
    final json = jsonDecode(payload) as Map<String, dynamic>;
    final authorization = LinkAuthorization.values.byName(
      json['authorization'] as String,
    );
    final token = json['token'] as String;
    if (authorization == LinkAuthorization.direct || token.isEmpty) {
      throw const FormatException('无效的 Echo Link 配对凭据');
    }
    return LinkCredential(
      token: token,
      authorization: authorization,
      clientId: json['clientId'] as String?,
    );
  }

  @override
  Future<void> save(Uri origin, LinkCredential credential) =>
      _methods.invokeMethod<void>('save', {
        'origin': origin.origin,
        'payload': jsonEncode({
          'token': credential.token,
          'authorization': credential.authorization.name,
          'clientId': credential.clientId,
        }),
      });

  @override
  Future<void> remove(Uri origin) =>
      _methods.invokeMethod<void>('remove', origin.origin);
}
