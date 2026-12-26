import 'package:flutter/services.dart';

class AppPermissions {
  const AppPermissions();

  static const _channel = MethodChannel('app.echo.platform/library');

  Future<({bool audio, bool notifications})> read() async {
    final values = (await _channel.invokeMapMethod<String, bool>(
      'appPermissions',
    ))!;
    return (
      audio: values['audio'] == true,
      notifications: values['notifications'] == true,
    );
  }

  Future<void> openSettings() =>
      _channel.invokeMethod<void>('openAppPermissions');

  Future<void> requestAudioAccess() async {
    await _channel.invokeMethod<bool>('requestAudioAccess');
  }

  /// Only meaningful after a denied request. Older hosts and interrupted
  /// dialogs leave both recovery paths available.
  Future<bool?> audioNeedsSettingsAfterDenial() async {
    try {
      return await _channel.invokeMethod<bool>('audioNeedsSettingsAfterDenial');
    } on Exception {
      return null;
    }
  }

  Future<void> requestNotifications() async {
    await _channel.invokeMethod<bool>('requestNotifications');
  }

  /// Android 按系统版本和目标地址判断，不弹窗。只传 origin，不传配对参数。
  Future<bool> hasLocalNetworkAccess({Uri? origin}) async =>
      await _channel.invokeMethod<bool>('hasLocalNetworkAccess', {
        if (origin != null) 'origin': origin.origin,
      }) ??
      false;

  // 同一 Activity 同时只能显示一个权限框。搜索、配对和投屏共用本次结果。
  static Future<bool>? _networkRequest;

  Future<bool> requestLocalNetwork() => _networkRequest ??= _channel
      .invokeMethod<bool>('requestLocalNetwork')
      .then((granted) => granted == true)
      .whenComplete(() => _networkRequest = null);
}
