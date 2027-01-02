import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

http.Response _json(Object data, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), status);

class _Pc {
  String selected = 'speakers';
  String? failure;
  int writes = 0;
  final zones = <String?>[];
  Completer<http.Response>? deferred;

  Map<String, Object> get selection => {
    'target': 'epoch-$selected',
    'selectedId': selected,
  };

  Map<String, Object> status(int zone, bool supported) => {
    'device': {'id': 'desktop', 'name': '书房 PC'},
    'capabilities': {
      'activeZone': zone,
      'playbackZones': [1, 2],
      if (supported) 'outputControl': 1,
    },
    'playback': {
      'state': 'paused',
      'positionMs': 72000,
      'durationMs': 226000,
      'track': {'title': '白夜', 'artist': '七月海岸'},
      'volume': .68,
      'volumeControlEnabled': true,
      'output': {
        ...selection,
        'deviceName': selected == 'speakers' ? '桌面音箱' : 'USB DAC',
      },
    },
  };

  CompanionSession session({bool paired = true, bool supported = true}) =>
      CompanionSession(
        LinkTarget.parse(
          paired
              ? 'echo://pair?host=127.0.0.1&pairingId=id&secret=sample'
              : 'http://127.0.0.1:26789',
        ),
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/pair')) {
            return _json({
              'apiVersion': 2,
              'clientId': 'phone',
              'accessToken': 'sample',
            });
          }
          final zone = request.url.queryParameters['zone'];
          if (path.endsWith('/status')) {
            return _json(status(int.parse(zone ?? '1'), supported));
          }
          expectSync(path, '/echo-link/v2/outputs');
          expectSync(request.headers['Authorization'], 'Bearer sample');
          zones.add(zone);
          if (request.method == 'PUT') {
            writes++;
            final body = jsonDecode(request.body);
            expectSync(body['target'], selection['target']);
            if (failure != null) {
              return _json({
                'error': {'code': failure},
              }, 409);
            }
            selected = body['id'];
            return _json(selection);
          }
          if (deferred != null) return deferred!.future;
          return _json({
            ...selection,
            'devices': [
              {'id': 'speakers', 'name': '桌面音箱', 'isDefault': true},
              {'id': 'dac', 'name': 'USB DAC', 'mode': 'asio'},
              {
                'id': 'bt',
                'name': 'Headphones (Bluetooth Wireless Stereo Audio)',
              },
            ],
          });
        }),
      );
}

Future<RemoteController> _show(WidgetTester tester, _Pc pc) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = pc.session();
  final remote = RemoteController()..setForeground(false);
  addTearDown(remote.dispose);
  final directory = DeviceLinkDirectory(
    remote: remote,
    session: (_) => session,
  );
  addTearDown(directory.dispose);
  remote.open(session, sample: false);
  await tester.pump();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: echoTheme(Brightness.light),
      home: LinkDevicePage(
        remote: remote,
        directory: directory,
        peer: directory.connected!,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('播放区 2'));
  await tester.pumpAndSettle();
  expect(find.text('Beta'), findsOneWidget);
  expect(find.text('ECHO PC 未测试'), findsOneWidget);
  await tester.tap(find.text('电脑输出'));
  await tester.pumpAndSettle();
  final sheet = find.byType(BottomSheet);
  for (final label in ['Beta', 'ECHO PC 未测试']) {
    expect(
      find.descendant(of: sheet, matching: find.text(label)),
      findsOneWidget,
    );
  }
  return remote;
}

void main() {
  test(
    'only paired players advertising outputControl can read or write',
    () async {
      final pc = _Pc();
      for (final session in [
        pc.session(paired: false),
        pc.session(supported: false),
      ]) {
        addTearDown(session.close);
        expect((await session.connect()).canControlOutput, isFalse);
        await expectLater(
          session.outputs.read(),
          throwsA(isA<LinkException>()),
        );
        await expectLater(
          session.outputs.select('epoch', 'dac'),
          throwsA(isA<LinkException>()),
        );
      }
      expect(
        LinkDevice.fromJson(
          pc.status(1, true),
          LinkRole.libraryOnly,
          LinkAuthorization.paired,
        ).canControlOutput,
        isFalse,
      );
      expect(pc.zones, isEmpty);
    },
  );

  test('zone changes invalidate pending device lists', () async {
    final pc = _Pc()..deferred = Completer<http.Response>();
    final session = pc.session();
    addTearDown(session.close);
    await session.connect();
    final read = session.outputs.read();
    await Future<void>.delayed(Duration.zero);
    await session.selectZone(2);
    pc.deferred!.complete(_json({...pc.selection, 'devices': []}));
    await expectLater(
      read,
      throwsA(
        isA<LinkException>().having((e) => e.code, 'code', 'zone_changed'),
      ),
    );
  });

  testWidgets('output modes stay distinct from a pinned default device', (
    tester,
  ) async {
    final pc = _Pc();
    await _show(tester, pc);
    expect(
      find.text('Headphones (Bluetooth Wireless Stereo Audio)'),
      findsOneWidget,
    );
    for (final id in ['default', 'automatic']) {
      final shortcut = find.byKey(ValueKey('pc-output-$id'));
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(pc.selected, id);
      await tester.tap(find.text('电脑输出'));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(shortcut).selected, isTrue);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('pc-output-speakers')))
            .selected,
        isFalse,
      );
    }
    expect(pc.writes, 2);
  });

  testWidgets('selects on zone 2 and follows changes made on the PC', (
    tester,
  ) async {
    final pc = _Pc();
    final remote = await _show(tester, pc);
    expect(find.text('ASIO'), findsOneWidget);
    expect(find.text('系统默认'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pc-output-speakers')));
    expect(pc.writes, 0);
    await tester.tap(find.byKey(const ValueKey('pc-output-dac')));
    await tester.pumpAndSettle();
    expect(pc.zones, ['2', '2']);
    expect(pc.writes, 1);
    expect(find.text('USB DAC'), findsOneWidget);
    expect(remote.remoteMode, isFalse);
    await tester.tap(find.text('电脑输出'));
    await tester.pumpAndSettle();
    expect(find.text('ASIO'), findsOneWidget);
    pc.selected = 'speakers';
    remote.refresh();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(remote.connectedPlayback?.outputTarget, 'epoch-speakers');
    expect(pc.zones, ['2', '2', '2', '2']);
    expect(find.text('ASIO'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('pc-output-speakers')))
          .selected,
      isTrue,
    );
    expect(pc.writes, 1);
    remote.disconnect();
    await tester.pumpAndSettle();
    expect(find.text('USB DAC'), findsNothing);
  });

  testWidgets('missing endpoint refreshes on demand without retrying a write', (
    tester,
  ) async {
    final pc = _Pc()..failure = 'output_missing';
    await _show(tester, pc);
    await tester.tap(find.byKey(const ValueKey('pc-output-dac')));
    await tester.pumpAndSettle();
    expect(find.textContaining('请刷新后重新选择'), findsOneWidget);
    await tester.tap(find.byTooltip('重新加载'));
    await tester.pumpAndSettle();
    expect(find.text('USB DAC'), findsOneWidget);
    expect(pc.writes, 1);
  });
}
