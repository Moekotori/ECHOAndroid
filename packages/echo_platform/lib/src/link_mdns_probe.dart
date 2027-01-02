import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 不经系统 NSD、直接在局域网里问一遍 `_echo-link._tcp`。
///
/// 部分 Android 机型（如小米 MIUI/HyperOS）的 NsdManager 会吞掉解析结果，
/// 电脑明明在广播，手机却一台也列不出来。这里从每个局域网地址的临时端口发
/// 一条 mDNS 查询：按 RFC 6762 §6.7，响应方会把 PTR、SRV、TXT 和 A 记录一次
/// 单播回来，不用再单独解析，也不需要占用 5353 端口或组播锁。
///
/// 只依赖 `dart:io`，结果与原生发现通道同形（serviceName/host/port/txt）。
class LinkMdnsProbe {
  LinkMdnsProbe({List<Duration>? schedule, this.interfaces = _lanAddresses})
    : schedule = schedule ?? _defaultSchedule;

  static const _service = '_echo-link._tcp.local';
  static final _group = InternetAddress('224.0.0.251');
  static const _port = 5353;
  static const _deviceLimit = 64;

  /// 每次查询距开始的时间。前几次密一些，之后每 5 秒补一次，直到取消。
  static const _defaultSchedule = [
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 3),
  ];
  static const _repeat = Duration(seconds: 5);

  final List<Duration> schedule;
  final Future<List<InternetAddress>> Function() interfaces;

  /// 订阅即开始查询，取消即关闭套接字。每次有新结果时发出全部已发现设备。
  Stream<List<Map<String, Object?>>> devices() {
    final found = <String, Map<String, Object?>>{};
    final sockets = <RawDatagramSocket>[];
    final timers = <Timer>[];
    late final StreamController<List<Map<String, Object?>>> out;
    var closed = false;

    void query() {
      for (var i = sockets.length - 1; i >= 0; i--) {
        try {
          sockets[i].send(echoLinkQuery, _group, _port);
        } on SocketException catch (e) {
          // Android 17 未授予定位/局域网权限时返回 EPERM (errno=1)，停止反复重试以免每 5s 空转。
          if (e.osError?.errorCode == 1) {
            sockets.removeAt(i).close();
          }
        }
      }
      if (sockets.isEmpty) {
        for (final timer in timers) {
          timer.cancel();
        }
        timers.clear();
      }
    }

    void receive(RawDatagramSocket socket) {
      Datagram? packet;
      while ((packet = socket.receive()) != null) {
        final datagram = packet!;
        var changed = false;
        for (final device in parseEchoLinkResponse(
          datagram.data,
          source: datagram.address,
        )) {
          final name = device['serviceName']! as String;
          if (found.length >= _deviceLimit && !found.containsKey(name)) {
            continue;
          }
          if (!_same(found[name], device)) {
            found[name] = device;
            changed = true;
          }
        }
        if (changed && !closed) out.add(List.unmodifiable(found.values));
      }
    }

    Future<void> start() async {
      final List<InternetAddress> addresses;
      try {
        addresses = await interfaces();
      } on SocketException {
        return;
      }
      for (final address in addresses) {
        if (closed) return;
        try {
          final socket = await RawDatagramSocket.bind(address, 0);
          if (closed) {
            socket.close();
            return;
          }
          // 绑定地址不决定组播从哪张网卡出去，需要显式指定。
          socket.setRawOption(
            RawSocketOption(
              RawSocketOption.levelIPv4,
              RawSocketOption.IPv4MulticastInterface,
              address.rawAddress,
            ),
          );
          socket.listen((event) {
            if (event == RawSocketEvent.read) receive(socket);
          });
          sockets.add(socket);
        } on SocketException {
          // VPN、热点等接口可能不允许绑定或组播，跳过即可。
        }
      }
      if (closed || sockets.isEmpty) return;
      for (final delay in schedule) {
        timers.add(Timer(delay, query));
      }
      timers.add(Timer.periodic(_repeat, (_) => query()));
    }

    out = StreamController<List<Map<String, Object?>>>(
      onListen: () => unawaited(start()),
      onCancel: () {
        closed = true;
        for (final timer in timers) {
          timer.cancel();
        }
        for (final socket in sockets) {
          socket.close();
        }
        sockets.clear();
      },
    );
    return out.stream;
  }

  static bool _same(Map<String, Object?>? a, Map<String, Object?> b) {
    if (a == null) return false;
    if (a['host'] != b['host'] || a['port'] != b['port']) return false;
    final ta = a['txt']! as Map<String, String>;
    final tb = b['txt']! as Map<String, String>;
    return ta.length == tb.length &&
        ta.entries.every((entry) => tb[entry.key] == entry.value);
  }

  /// 本机所有私有网段的 IPv4 地址（不含回环和链路本地）。
  static Future<List<InternetAddress>> _lanAddresses() async {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    return [
      for (final interface in list)
        for (final address in interface.addresses)
          if (_isLan(address)) address,
    ];
  }

  static bool _isLan(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length != 4) return false;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }
}

/// `_echo-link._tcp.local` 的 PTR 查询。
final Uint8List echoLinkQuery = () {
  final bytes = BytesBuilder()
    ..add(const [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0])
    ..add(_encodeName(LinkMdnsProbe._service))
    ..add(const [0, 12, 0, 1]);
  return bytes.toBytes();
}();

List<int> _encodeName(String name) => [
  for (final label in name.split('.')) ...[label.length, ...label.codeUnits],
  0,
];

/// 从一条 mDNS 响应里取出所有 Echo Link 服务。
///
/// 地址优先用发出这条响应的地址：手机能收到它的单播，就一定连得上它。
/// 只有响应里的 A 记录都不包含该地址时（替别人应答的代理），才用 A 记录。
List<Map<String, Object?>> parseEchoLinkResponse(
  Uint8List data, {
  InternetAddress? source,
}) {
  try {
    return _DnsReader(data).echoLinkServices(source);
  } on RangeError {
    return const [];
  } on FormatException {
    return const [];
  }
}

class _DnsReader {
  _DnsReader(this.data) : view = ByteData.sublistView(data);

  final Uint8List data;
  final ByteData view;
  var offset = 0;

  static const _a = 1, _ptr = 12, _txt = 16, _srv = 33;

  int _u16() {
    final value = view.getUint16(offset);
    offset += 2;
    return value;
  }

  String _name() => _labels().join('.').toLowerCase();

  String _text(int start, int end) =>
      utf8.decode(data.sublist(start, end), allowMalformed: true);

  List<String> _labels() {
    final labels = <String>[];
    var at = offset;
    int? resume;
    var jumps = 0;
    while (true) {
      final length = data[at];
      if (length == 0) {
        at += 1;
        break;
      }
      if (length & 0xC0 == 0xC0) {
        if (++jumps > 32) throw const FormatException('DNS name loop');
        resume ??= at + 2;
        at = ((length & 0x3F) << 8) | data[at + 1];
        continue;
      }
      if (length & 0xC0 != 0) throw const FormatException('DNS label');
      labels.add(_text(at + 1, at + 1 + length));
      at += 1 + length;
    }
    offset = resume ?? at;
    return labels;
  }

  List<Map<String, Object?>> echoLinkServices(InternetAddress? source) {
    if (data.length < 12) return const [];
    final flags = view.getUint16(2);
    if (flags & 0x8000 == 0) return const []; // 查询，不是响应。
    offset = 4;
    final counts = [_u16(), _u16(), _u16(), _u16()];
    for (var i = 0; i < counts[0]; i++) {
      _name();
      offset += 4;
    }

    final instances = <String, String>{}; // 小写全名 → 显示用实例名
    final srv = <String, (int, String)>{};
    final txt = <String, Map<String, String>>{};
    final hosts = <String, List<String>>{};
    final records = counts[1] + counts[2] + counts[3];
    for (var i = 0; i < records; i++) {
      final owner = _name();
      final type = _u16();
      offset += 6; // class + TTL
      final length = _u16();
      final end = offset + length;
      if (end > data.length) throw RangeError('DNS record');
      switch (type) {
        case _ptr when owner == LinkMdnsProbe._service:
          // 显示名取实例的原始首个标签（保留大小写和中文）。
          final labels = _labels();
          if (labels.isNotEmpty) {
            instances[labels.join('.').toLowerCase()] = labels.first;
          }
        case _srv:
          offset += 4; // priority + weight
          final port = _u16();
          srv[owner] = (port, _name());
        case _txt:
          final entries = <String, String>{};
          var at = offset;
          while (at < end) {
            final size = data[at];
            final text = _text(at + 1, at + 1 + size);
            at += 1 + size;
            final split = text.indexOf('=');
            if (split <= 0) continue;
            final value = text.substring(split + 1).trim();
            if (value.isNotEmpty) entries[text.substring(0, split)] = value;
          }
          txt[owner] = entries;
        case _a when length == 4:
          (hosts[owner] ??= []).add(
            InternetAddress.fromRawAddress(data.sublist(offset, end)).address,
          );
      }
      offset = end;
    }

    final out = <Map<String, Object?>>[];
    for (final MapEntry(key: full, value: name) in instances.entries) {
      final record = srv[full];
      if (record == null) continue;
      final (port, target) = record;
      if (port < 1 || port > 65535) continue;
      final addresses = hosts[target] ?? const <String>[];
      final from = source?.type == InternetAddressType.IPv4
          ? source!.address
          : null;
      final host = from != null && (addresses.isEmpty || addresses.contains(from))
          ? from
          : addresses.firstOrNull;
      if (host == null) continue;
      out.add({
        'serviceName': name,
        'host': host,
        'port': port,
        'txt': Map<String, String>.unmodifiable(txt[full] ?? const {}),
      });
    }
    return out;
  }
}
