import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../remote_controller.dart';
import '../saved_link_devices.dart';
import 'hub_models.dart';
import 'link_directory.dart';

/// 正式设备目录：系统发现（Android NSD / iOS Bonjour）+ 已保存设备 + 当前会话。
///
/// 会话归 [RemoteController] 所有，这里只决定连接哪台、何时自动重连。
/// 列表按 origin 合并：同一台电脑的已保存记录、发现结果和当前会话只出现一次。
class DeviceLinkDirectory extends LinkDirectory {
  DeviceLinkDirectory({
    required this.remote,
    required this.session,
    this.saved,
    this.discover,
    this.permissions,
    this.onNetworkGranted,
  }) {
    remote.addListener(notifyListeners);
  }

  final RemoteController remote;
  final CompanionSession Function(LinkTarget) session;
  final SavedLinkDevices? saved;
  final AppPermissions? permissions;
  final void Function()? onNetworkGranted;

  /// 局域网发现；为 null 时（网页调试）只能手动添加。
  final Stream<List<DiscoveredLinkDevice>> Function()? discover;

  StreamSubscription<List<DiscoveredLinkDevice>>? _discovery;
  Timer? _timeout;
  List<DiscoveredLinkDevice> _found = const [];
  bool _autoChecked = false;
  bool _disposed = false;
  Object? _scanCheck;
  Object? _connectionCheck;
  bool _resumeDiscovery = false;
  bool _permissionRequired = false;

  /// 正在把已保存的电脑搬到新地址，期间不重复触发。
  bool _relocating = false;

  static String _key(Uri origin) => origin.toString();

  @override
  bool get scanning => _discovery != null;

  @override
  bool get permissionRequired => _permissionRequired;

  /// 只在用户打开设备页或发起连接时申请。后台恢复和公网地址不弹窗。
  Future<bool> _allowNetwork({
    Uri? origin,
    required bool request,
    required bool Function() current,
  }) async {
    final access = permissions!;
    try {
      if (await access.hasLocalNetworkAccess(origin: origin)) {
        // 公网地址能访问不代表局域网已获授权。
        if (origin == null && current()) {
          _setPermissionRequired(false);
          onNetworkGranted?.call();
        }
        return true;
      }
      if (!request || !current()) return false;
      final allowed = await access.requestLocalNetwork();
      if (current()) {
        _setPermissionRequired(!allowed);
        if (allowed) onNetworkGranted?.call();
      }
      return allowed;
    } on Exception {
      if (request && current()) _setPermissionRequired(true);
      return false;
    }
  }

  void _setPermissionRequired(bool value) {
    if (_permissionRequired == value || _disposed) return;
    _permissionRequired = value;
    notifyListeners();
  }

  @override
  List<LinkPeer> get peers {
    final out = <String, LinkPeer>{};
    for (final entry in saved?.entries ?? const <SavedLinkDevice>[]) {
      final key = _key(entry.origin);
      out[key] = LinkPeer(
        id: key,
        name: entry.name,
        kind: 'pc',
        state: PeerState.offline,
        address: entry.origin.authority,
        paired: entry.paired,
        libraryOnly: entry.role == LinkRole.libraryOnly,
      );
    }
    for (final device in _found) {
      var key = _key(device.origin);
      var known = out[key];
      // 换了地址的已保存电脑并进原来那一行，显示新地址，仍算已配对。
      if (known == null) {
        if (_savedAt(device) case final entry?) {
          key = _key(entry.origin);
          known = out[key];
        }
      }
      final state = _needsPairing(device) && known?.paired != true
          ? PeerState.discovered
          : PeerState.available;
      out[key] =
          known?.copyWith(state: state, address: device.origin.authority) ??
          LinkPeer(
            id: key,
            name: device.name,
            kind: 'pc',
            state: state,
            address: device.origin.authority,
            libraryOnly: device.role == LinkRole.libraryOnly,
          );
    }
    if (remote.companion case final active?) {
      final key = _key(active.target.origin);
      final known = out[key];
      final device = active.currentDevice;
      final state = remote.connectedDevice != null
          ? PeerState.connected
          : remote.busy
          ? PeerState.connecting
          : remote.requiresPairing
          ? PeerState.discovered
          : PeerState.offline;
      out[key] = LinkPeer(
        id: key,
        name: device?.name ?? known?.name ?? active.target.origin.authority,
        kind: 'pc',
        state: state,
        address: active.target.origin.authority,
        paired: device != null
            ? device.authorization != LinkAuthorization.direct
            : known?.paired ?? false,
        libraryOnly: device != null
            ? !device.canControlPlayback
            : known?.libraryOnly ?? false,
      );
    }
    return out.values.toList()
      ..sort((a, b) => peerOrder(a.state).compareTo(peerOrder(b.state)));
  }

  static bool _needsPairing(DiscoveredLinkDevice device) =>
      device.requiresPairing && device.role == LinkRole.player;

  static bool _sameDevice(SavedLinkDevice entry, DiscoveredLinkDevice device) =>
      entry.deviceId != null &&
      entry.deviceId == device.id &&
      entry.role == device.role;

  /// 局域网里这台电脑对应的已保存记录，但记录里还是旧地址。
  SavedLinkDevice? _savedAt(DiscoveredLinkDevice device) {
    final entries = saved?.entries ?? const <SavedLinkDevice>[];
    if (entries.any((e) => e.origin == device.origin)) return null;
    return entries
        .where((e) => e.origin != device.origin && _sameDevice(e, device))
        .firstOrNull;
  }

  /// 已保存的电脑在局域网里出现在了别的地址（旧地址没再出现）。
  DiscoveredLinkDevice? _movedTo(SavedLinkDevice entry) {
    if (_found.any((d) => d.origin == entry.origin)) return null;
    return _found
        .where((d) => d.origin != entry.origin && _sameDevice(entry, d))
        .firstOrNull;
  }

  /// 把已保存的电脑和凭据搬到新地址后连接。凭据读不到时返回 null。
  Future<LinkAddResult?> _relocate(SavedLinkDevice entry, Uri origin) async {
    final store = saved;
    if (store == null || _relocating) return null;
    _relocating = true;
    try {
      final moved = await store.move(entry, origin);
      if (moved == null || _disposed) return null;
      return await _open(moved.target);
    } finally {
      _relocating = false;
    }
  }

  @override
  void rescan({bool requestPermission = false}) {
    final discover = this.discover;
    if (discover == null || _discovery != null || _disposed) return;
    if (permissions != null) {
      if (_scanCheck != null && !requestPermission) return;
      final check = _scanCheck = Object();
      bool current() => identical(check, _scanCheck);
      unawaited(
        _allowNetwork(request: requestPermission, current: current).then((
          allowed,
        ) {
          if (!current()) return;
          _scanCheck = null;
          _resumeDiscovery = !allowed && _permissionRequired;
          if (allowed) _startDiscovery(discover);
        }),
      );
      return;
    }
    _startDiscovery(discover);
  }

  void _startDiscovery(Stream<List<DiscoveredLinkDevice>> Function() discover) {
    // 恢复搜索时 NSD 会先清空列表，再重发刚点过的电脑。只为本轮新出现的
    // 目标提前重试一次，避免其他设备的公告绕过会话的重试间隔。
    final active = remote.companion;
    final origin = active?.target.origin;
    var waiting = origin != null && !_found.any((d) => d.origin == origin);
    _discovery = discover().listen((devices) {
      _found = devices;
      _maybeReconnect();
      if (waiting && devices.any((d) => d.origin == origin)) {
        waiting = false;
        if (identical(remote.companion, active)) remote.retryWhenSeen();
      }
      notifyListeners();
    }, onError: (Object _) => pause());
    _timeout = Timer(const Duration(seconds: 25), pause);
    notifyListeners();
  }

  @override
  void pause() {
    _scanCheck = null;
    _resumeDiscovery = false;
    _timeout?.cancel();
    final discovery = _discovery;
    if (discovery == null) return;
    _discovery = null;
    unawaited(discovery.cancel());
    if (!_disposed) notifyListeners();
  }

  /// 冷启动时在原地址续连上次使用的设备，不等局域网发现，也不需要先打开互联页。
  ///
  /// 电脑暂时不在线时会话留着，由 [RemoteController] 静默重试；凭据被撤销（401）
  /// 才提示重新配对。用户显式断开后 [SavedLinkDevices] 停止自动续连。
  ///
  /// 原地址连不上时搜一轮局域网：电脑换了 IP 也能按设备 ID 找回来。回到前台时
  /// 若还没连上，同样再搜一轮。
  void restore() {
    if (_disposed || _connectionCheck != null || _scanCheck != null) return;
    if (_resumeDiscovery) rescan();
    final last = saved?.reconnectTarget;
    if (last == null) return;
    if (_autoChecked) {
      if (remote.connectedDevice == null &&
          remote.hasSession &&
          remote.hasError &&
          !remote.requiresPairing) {
        rescan();
      }
      return;
    }
    if (remote.hasSession) return;
    unawaited(
      _connectTarget(last.target, request: false).then((result) {
        if (result == LinkAddResult.unreachable &&
            !_disposed &&
            remote.connectedDevice == null) {
          rescan();
        }
      }),
    );
  }

  /// 发现上次使用的设备时自动续连；用户显式断开后 [SavedLinkDevices] 停止自动续连。
  /// 上次的电脑换了地址时，搬过去再连（包括启动续连正打在旧地址上的情况）。
  void _maybeReconnect() {
    final last = saved?.reconnectTarget;
    if (last == null || _relocating || _connectionCheck != null) return;
    if (_movedTo(last) case final moved?) {
      final active = remote.companion;
      final stale =
          active != null &&
          active.target.origin == last.origin &&
          remote.connectedDevice == null;
      if (stale || (!_autoChecked && active == null)) {
        unawaited(_relocate(last, moved.origin));
      }
      return;
    }
    if (_autoChecked || remote.hasSession) return;
    final seen = _found.any(
      (device) =>
          device.origin == last.origin &&
          device.role == last.role &&
          (last.deviceId == null || device.id == last.deviceId) &&
          (last.paired || !_needsPairing(device)),
    );
    if (seen) unawaited(_open(last.target));
  }

  LinkTarget? _targetFor(String id) {
    for (final entry in saved?.entries ?? const <SavedLinkDevice>[]) {
      if (_key(entry.origin) == id) return entry.target;
    }
    for (final device in _found) {
      if (_key(device.origin) == id) return device.target;
    }
    return null;
  }

  /// 连接并等到首个状态读取结束，按结果给出界面提示。
  @override
  Future<LinkAddResult> connect(String id) async {
    final target = _targetFor(id);
    if (target == null) return LinkAddResult.unreachable;
    final entry = saved?.entries.where((e) => _key(e.origin) == id).firstOrNull;
    return _connectTarget(target, entry: entry);
  }

  Future<LinkAddResult> _connectTarget(
    LinkTarget target, {
    SavedLinkDevice? entry,
    bool request = true,
  }) async {
    if (_disposed) return LinkAddResult.unreachable;
    final moved = entry == null ? null : _movedTo(entry);
    if (permissions != null) {
      final check = _connectionCheck = Object();
      bool current() => identical(check, _connectionCheck);
      final allowed = await _allowNetwork(
        origin: moved?.origin ?? target.origin,
        request: request,
        current: current,
      );
      if (!current()) return LinkAddResult.unreachable;
      _connectionCheck = null;
      if (!allowed) return LinkAddResult.localNetworkDenied;
    }
    if (entry != null && moved != null) {
      if (await _relocate(entry, moved.origin) case final result?) {
        return result;
      }
    }
    if (_disposed) return LinkAddResult.unreachable;
    return _open(target);
  }

  Future<LinkAddResult> _open(LinkTarget target) {
    _autoChecked = true;
    pause();
    final next = session(target);
    remote.open(next, sample: false);
    return _outcome(next, pairing: target.pairingId != null);
  }

  Future<LinkAddResult> _outcome(
    CompanionSession next, {
    required bool pairing,
  }) async {
    final done = Completer<LinkAddResult>();
    void check() {
      if (done.isCompleted) return;
      if (!identical(remote.companion, next)) {
        done.complete(LinkAddResult.unreachable);
      } else if (remote.busy) {
        return;
      } else if (next.currentDevice != null && !remote.hasError) {
        done.complete(LinkAddResult.connected);
      } else if (remote.requiresPairing) {
        done.complete(
          pairing ? LinkAddResult.pairingRejected : LinkAddResult.needsPairing,
        );
      } else if (remote.hasError) {
        done.complete(LinkAddResult.unreachable);
      }
    }

    remote.addListener(check);
    check();
    try {
      return await done.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          // 包括系统凭据读写在内的总时限。只结束仍在等待的这次连接。
          if (identical(remote.companion, next) && remote.busy) {
            remote.disconnect();
          }
          return LinkAddResult.unreachable;
        },
      );
    } finally {
      remote.removeListener(check);
    }
  }

  @override
  void disconnect(String id) {
    _connectionCheck = null;
    final active = remote.companion;
    if (active == null || _key(active.target.origin) != id) return;
    saved?.stopAutoReconnect();
    remote.disconnect();
    rescan();
  }

  @override
  Future<void> forget(String id) async {
    _connectionCheck = null;
    final active = remote.companion;
    if (active != null && _key(active.target.origin) == id) {
      saved?.stopAutoReconnect();
      remote.disconnect();
    }
    final entry = saved?.entries.where((e) => _key(e.origin) == id).firstOrNull;
    if (entry != null) await saved!.forget(entry);
    if (!_disposed) notifyListeners();
  }

  /// 地址沿用已保存的授权；配对链接经 `POST v2/pair` 换取凭据。
  @override
  Future<LinkAddResult> add(String input) {
    LinkTarget target;
    try {
      target = LinkTarget.parse(input);
    } on FormatException {
      return Future.value(LinkAddResult.invalid);
    }
    if (target.pairingId == null && target.token == null) {
      target = _targetFor(_key(target.origin)) ?? target;
    }
    return _connectTarget(target);
  }

  @override
  void dispose() {
    _disposed = true;
    _connectionCheck = null;
    pause();
    remote.removeListener(notifyListeners);
    super.dispose();
  }
}
