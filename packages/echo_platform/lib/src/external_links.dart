import 'package:flutter/services.dart';

/// 用系统浏览器或对应应用打开外部网址，例如商店页。
class ExternalLinks {
  const ExternalLinks();
  static const _channel = MethodChannel('app.echo.platform/links');

  /// 系统能打开时返回 true；没有可用应用或平台未实现时返回 false。
  Future<bool> open(String url) async {
    try {
      return await _channel.invokeMethod<bool>('open', {'url': url}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
