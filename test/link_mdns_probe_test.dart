import 'dart:async';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:echo_platform/src/link_mdns_probe.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// GPUI（mdns-sd 0.21）对临时端口查询的真实单播响应：PTR + SRV/TXT/A。
final _gpuiReply = _hex(
  '0000840000010001000000030a5f6563686f2d6c696e6b045f746370056c6f63616c0000'
  '0c0001c00c000c00010000000a0019165043204543484f20283335623536363334353531'
  '6129c00cc033002100010000000a001f0000000068a5166563686f2d6c696e6b2d333562'
  '353636333435353161c01cc033001000010000000a00a50e6e616d653d4d6f656b6f746f'
  '72692c64657669636549643d70632d61663137316161343064393034643431383838626334'
  '316463343136633363360976657273696f6e3d310c76657273696f6e733d312c320c617574'
  '683d70616972696e67086469726563743d31096c6962726172793d310f72656d6f7465436f'
  '6e74726f6c3d3115617069506174683d2f6563686f2d6c696e6b2f76320b726f6c653d706c'
  '61796572c05e000100010000000a0004c0a8010a',
);

Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

void main() {
  test('query asks for the Echo Link PTR record', () {
    expect(
      echoLinkQuery,
      _hex(
        '000000000001000000000000'
        '0a5f6563686f2d6c696e6b045f746370056c6f63616c00000c0001',
      ),
    );
  });

  test('reads a GPUI reply into the platform discovery shape', () {
    final devices = parseEchoLinkResponse(
      _gpuiReply,
      source: InternetAddress('192.168.1.10'),
    );
    expect(devices, hasLength(1));
    final device = DiscoveredLinkDevice.fromPlatform(devices.single);
    expect(device.name, 'Moekotori');
    expect(device.serviceName, 'PC ECHO (35b56634551a)');
    expect(device.origin, Uri.parse('http://192.168.1.10:26789'));
    expect(device.id, 'pc-af171aa40d904d41888bc41dc416c3c6');
    expect(device.role, LinkRole.player);
    expect(device.requiresPairing, isFalse);
    expect(device.txt['apipath'], '/echo-link/v2');
  });

  test('falls back to the A record when the sender is not the host', () {
    for (final source in [null, InternetAddress('192.168.1.99')]) {
      final devices = parseEchoLinkResponse(_gpuiReply, source: source);
      expect(devices.single['host'], '192.168.1.10');
    }
  });

  test('ignores queries, truncated and foreign packets', () {
    expect(parseEchoLinkResponse(echoLinkQuery), isEmpty);
    for (var cut = 0; cut < _gpuiReply.length; cut += 7) {
      expect(
        () => parseEchoLinkResponse(Uint8List.sublistView(_gpuiReply, 0, cut)),
        returnsNormally,
      );
    }
    final other = Uint8List.fromList(_gpuiReply);
    other[14] = 0x61; // _echo-link → _acho-link
    expect(parseEchoLinkResponse(other), isEmpty);
  });

  group('mergeLinkDiscovery', () {
    final reply = parseEchoLinkResponse(
      _gpuiReply,
      source: InternetAddress('192.168.1.10'),
    );

    test('keeps searching with the probe when system discovery fails', () async {
      final native = StreamController<List<Map<Object?, Object?>>>();
      final probe = StreamController<List<Map<String, Object?>>>();
      final seen = <List<DiscoveredLinkDevice>>[];
      final errors = <Object>[];
      final sub = mergeLinkDiscovery(
        native.stream,
        probe.stream,
      ).listen(seen.add, onError: errors.add);

      native.addError(PlatformException(code: 'linkDiscovery'));
      probe.add(reply);
      await pumpEventQueue();

      expect(errors, isEmpty);
      expect(seen.last.single.origin.port, 26789);
      await sub.cancel();
    });

    test('a cached NSD address cannot replace a live mDNS reply', () async {
      final native = StreamController<List<Map<Object?, Object?>>>();
      final probe = StreamController<List<Map<String, Object?>>>();
      final seen = <List<DiscoveredLinkDevice>>[];
      final sub = mergeLinkDiscovery(native.stream, probe.stream).listen(
        seen.add,
      );

      final cached = {...reply.single, 'host': '192.168.2.10', 'port': 12345};
      native.add([cached]);
      await pumpEventQueue();
      expect(seen.last.single.origin.host, '192.168.2.10');
      probe.add(reply);
      await pumpEventQueue();
      native.add([cached]);
      await pumpEventQueue();

      expect(seen.last.single.origin, Uri.parse('http://192.168.1.10:26789'));
      await sub.cancel();
    });

    test('forwards errors when there is no probe', () async {
      final native = StreamController<List<Map<Object?, Object?>>>();
      final errors = <Object>[];
      final sub = mergeLinkDiscovery(
        native.stream,
        null,
      ).listen((_) {}, onError: errors.add);

      native.addError(PlatformException(code: 'linkDiscovery'));
      await pumpEventQueue();

      expect(errors, hasLength(1));
      await sub.cancel();
    });
  });
}
