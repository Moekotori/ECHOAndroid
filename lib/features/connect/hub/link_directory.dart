import 'package:flutter/foundation.dart';

import 'hub_models.dart';

/// 手动地址或配对链接的处理结果。
enum LinkAddResult {
  connected,

  /// 已换设备或取消连接，旧请求无需提示。
  superseded,

  /// 电脑要求授权：需要电脑生成的配对链接。
  needsPairing,

  /// 配对链接无效或已过期。
  pairingRejected,
  accessDenied,
  localNetworkDenied,
  unreachable,
  invalid,
}

/// 局域网里的 Echo Link 设备目录：自动发现、配对、连接与切换。
///
/// 进入互联页即开始搜索。规则：
/// - 已配对设备在被发现前显示为离线，被发现后变为可连接。
/// - 上次连接的设备在应用启动时按原地址续连，被发现时也会自动连接；显式断开后不再自动连接。
/// - 同一时间只连接一台，连接新设备会关闭旧会话。
/// - 需要授权的新电脑用电脑生成的配对链接（`POST v2/pair`）完成配对，
///   电脑二维码经系统相机打开同一链接。
///
/// 真实实现见 [DeviceLinkDirectory]，样例见 `lib/preview/`。
abstract class LinkDirectory extends ChangeNotifier {
  /// 按「已连接 → 连接中 → 可连接 → 新发现 → 离线」排序后的设备。
  List<LinkPeer> get peers;

  /// 是否正在局域网搜索。搜索一轮后自动停下，可以 [rescan]。
  bool get scanning;

  LinkPeer? get connected =>
      peers.where((p) => p.state == PeerState.connected).firstOrNull;

  bool get permissionRequired => false;

  /// 非用户发起的搜索只检查权限，不弹出系统授权框。
  void rescan({bool requestPermission = false});

  /// 页面离屏时停止搜索，节省电量与组播锁。
  void pause() {}

  /// 连接可连接的设备（已配对、直连或只读 Bridge），等到首次读取状态结束。
  Future<LinkAddResult> connect(String id);

  void disconnect(String id);

  /// 从已保存列表移除并删除凭据，之后需要重新配对。
  Future<void> forget(String id);

  /// 手动地址或配对链接：跨网段、VPN 或系统发现被屏蔽时使用。
  Future<LinkAddResult> add(String input);
}

int peerOrder(PeerState s) => switch (s) {
  PeerState.connected => 0,
  PeerState.connecting => 1,
  PeerState.available => 2,
  PeerState.discovered => 3,
  PeerState.pairing => 3,
  PeerState.offline => 4,
};
