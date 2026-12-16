import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef AppRelease = ({String version, String notes, int size});

class AppUpdates {
  const AppUpdates();
  static const _channel = MethodChannel('app.echo.platform/updates');
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 直连 GitHub 的更新源，也是默认值。
  static const directSource = 'github';

  /// 更新源 ID 到显示用主机名。除直连外都是 GitHub Release 的加速代理：
  /// 清单里仍是 GitHub 的原始地址，安装包照常核对 SHA-256 和签名。
  /// ID 与 ECHOAndroid 的 `GithubUpdateSource` 一致。
  static const sources = <String, String?>{
    directSource: null,
    'ghfast': 'ghfast.top',
    'ghproxy-net': 'ghproxy.net',
    'gh-proxy': 'gh-proxy.org',
    'gh-proxy-hk': 'hk.gh-proxy.org',
    'gh-proxy-cdn': 'cdn.gh-proxy.org',
    'gh-proxy-edgeone': 'edgeone.gh-proxy.org',
  };

  /// [source] 是 [sources] 里的 ID，检查和之后的下载都走它；不给时沿用上次的选择。
  Future<AppRelease?> check({required bool manual, String? source}) async {
    final info = await _channel.invokeMapMethod<String, dynamic>('check', {
      'manual': manual,
      'source': ?source,
    });
    return info == null
        ? null
        : (
            version: info['version'] as String,
            notes: info['notes'] as String,
            size: info['size'] as int,
          );
  }

  Future<void> download(ValueChanged<int> progress, {String? source}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') progress(call.arguments as int);
    });
    try {
      await _channel.invokeMethod<void>('download', {'source': ?source});
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  Future<bool> install() async =>
      (await _channel.invokeMethod<bool>('install'))!;
}
