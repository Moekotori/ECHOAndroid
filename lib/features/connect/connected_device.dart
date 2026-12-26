import 'package:flutter/widgets.dart';

import 'hub/link_directory.dart';
import 'remote_controller.dart';

/// 页面只在连接的设备变化时更新，播放进度由播放区单独订阅。
class ConnectedDevice extends InheritedWidget {
  const ConnectedDevice({
    super.key,
    required this.name,
    required this.sample,
    this.remoteMode = false,
    this.controller,
    this.directory,
    required super.child,
  });

  final String? name;
  final bool sample;

  /// 开启时 PC 曲库的点播在电脑上输出，见 [RemoteController.remoteMode]。
  final bool remoteMode;
  final RemoteController? controller;

  /// Echo Link 设备目录，设置里的「配对新电脑」直接用它配对。
  final LinkDirectory? directory;

  static ConnectedDevice of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConnectedDevice>()!;

  @override
  bool updateShouldNotify(ConnectedDevice old) =>
      name != old.name ||
      sample != old.sample ||
      remoteMode != old.remoteMode ||
      controller != old.controller ||
      directory != old.directory;
}
