import 'dart:async';

import '../features/connect/hub/hub_models.dart';
import '../features/connect/hub/link_directory.dart';

/// 样例局域网：进入页面后陆续发现设备，上次连接的「MyGO」被找到时自动连上。
class SampleLinkDirectory extends LinkDirectory {
  SampleLinkDirectory() {
    rescan();
  }

  final Map<String, LinkPeer> _peers = {
    'study': const LinkPeer(
      id: 'study',
      name: 'MyGO',
      kind: 'pc',
      state: PeerState.offline,
      address: '192.168.1.20:26789',
      paired: true,
    ),
    'mbp': const LinkPeer(
      id: 'mbp',
      name: '客厅 MacBook',
      kind: 'laptop',
      state: PeerState.offline,
      address: '192.168.1.33:26789',
      paired: true,
    ),
  };

  /// 每轮搜索里按时间出现的设备：(延迟毫秒, 设备)。
  static const _lan = [
    (700, 'study', null),
    (
      1700,
      'studio',
      LinkPeer(
        id: 'studio',
        name: 'STUDIO-WS',
        kind: 'pc',
        state: PeerState.discovered,
        address: '192.168.1.42:26789',
      ),
    ),
    (
      2800,
      'pad',
      LinkPeer(
        id: 'pad',
        name: 'Bridge',
        kind: 'pc',
        state: PeerState.available,
        address: '192.168.1.51:26789',
        libraryOnly: true,
      ),
    ),
  ];

  String? _lastUsed = 'study';
  bool _scanning = false;
  final _timers = <Timer>[];

  @override
  List<LinkPeer> get peers =>
      _peers.values.toList()
        ..sort((a, b) => peerOrder(a.state).compareTo(peerOrder(b.state)));

  @override
  bool get scanning => _scanning;

  bool _disposed = false;

  void _set(LinkPeer p) {
    if (_disposed) return;
    _peers[p.id] = p;
    notifyListeners();
  }

  void _after(int ms, void Function() f) =>
      _timers.add(Timer(Duration(milliseconds: ms), f));

  @override
  void rescan({bool requestPermission = false}) {
    if (_scanning) return;
    _scanning = true;
    notifyListeners();
    for (final (delay, id, fresh) in _lan) {
      _after(delay, () {
        final known = _peers[id];
        if (known == null && fresh != null) {
          _set(fresh);
        } else if (known != null && known.state == PeerState.offline) {
          _set(known.copyWith(state: PeerState.available));
          if (id == _lastUsed && connected == null) connect(id);
        }
      });
    }
    _after(6000, () {
      _scanning = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  Future<LinkAddResult> connect(String id) async {
    final target = _peers[id];
    if (target == null) return LinkAddResult.unreachable;
    if (target.state == PeerState.discovered) return LinkAddResult.needsPairing;
    for (final p in _peers.values.toList()) {
      if (p.state == PeerState.connected || p.state == PeerState.connecting) {
        _set(p.copyWith(state: PeerState.available));
      }
    }
    _set(target.copyWith(state: PeerState.connecting));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (_peers[id]?.state != PeerState.connecting) {
      return LinkAddResult.unreachable;
    }
    _lastUsed = id;
    _set(target.copyWith(state: PeerState.connected, paired: true));
    return LinkAddResult.connected;
  }

  @override
  void disconnect(String id) {
    final p = _peers[id];
    if (p == null) return;
    _set(p.copyWith(state: PeerState.available));
  }

  @override
  Future<void> forget(String id) async {
    final p = _peers[id];
    if (p == null) return;
    if (_lastUsed == id) _lastUsed = null;
    _set(p.copyWith(state: PeerState.discovered, paired: false));
  }

  /// 样例里任何 `echo://pair` 链接都配对给第一台待配对设备，普通地址按手动添加处理。
  @override
  Future<LinkAddResult> add(String input) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (input.contains('pair')) {
      final pending = _peers.values
          .where((p) => p.state == PeerState.discovered)
          .firstOrNull;
      if (pending == null) return LinkAddResult.pairingRejected;
      _set(pending.copyWith(state: PeerState.available, paired: true));
      return connect(pending.id);
    }
    final id = 'manual-$input';
    _set(
      LinkPeer(
        id: id,
        name: input,
        kind: 'pc',
        state: PeerState.discovered,
        address: input,
      ),
    );
    return LinkAddResult.needsPairing;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }
}
