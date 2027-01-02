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

void main() {
  testWidgets('切换播放区后当前歌曲和控制目标同步更新', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    final writes = <String?>[];
    CompanionSession session(LinkTarget target) => CompanionSession(
      target,
      client: MockClient((request) async {
        final zone = request.url.queryParameters['zone'];
        if (request.method == 'POST') writes.add(zone);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'device': {'name': '书房 PC', 'id': 'desktop'},
              'capabilities': {
                'playbackZones': [1, 2],
                'activeZone': zone == '2' ? 2 : 1,
                'companionPlaybackControls': true,
              },
              'playback': {
                'state': 'paused',
                'epoch': zone ?? '1',
                'positionMs': 72000,
                'durationMs': 226000,
                'playbackId': 'instance:$zone',
                'volume': .68,
                'volumeControlEnabled': true,
                'track': {
                  'id': '7',
                  'title': zone == '2' ? '潮汐' : '白夜',
                  'artist': '七月海岸',
                  'album': '海岸线',
                  if (zone == '2') ...{
                    'codec': 'flac',
                    'sampleRate': 44100,
                    'bitDepth': 16,
                    'bitrate': 889000,
                  },
                },
              },
            }),
          ),
          200,
        );
      }),
    );
    final directory = DeviceLinkDirectory(remote: remote, session: session);
    addTearDown(directory.dispose);
    remote.open(session(LinkTarget.parse('192.168.1.2:26789')), sample: false);
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationDelegates,
        theme: echoTheme(Brightness.light),
        home: LinkDevicePage(
          peer: directory.connected!,
          directory: directory,
          remote: remote,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('白夜'), findsOneWidget);
    await tester.tap(find.text('播放区 2'));
    await tester.pumpAndSettle();
    expect(find.text('潮汐'), findsOneWidget);
    expect(find.text('FLAC · 16 bit · 44.1 kHz · 889 kbps'), findsOneWidget);
    expect(find.text('电脑插件'), findsNothing);
    expect(find.text('白夜'), findsNothing);
    remote.setVolume(.45);
    await tester.pumpAndSettle();
    expect(writes, ['2']);
    await tester.tap(find.text('播放区 1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('kbps'), findsNothing);
    expect(find.text('白夜'), findsOneWidget);
  });
}
