import 'package:flutter/services.dart' show MethodChannel;
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/hub/devices_pane.dart';
import 'package:echo_mobile/features/connect/hub/link_hub_services.dart';
import 'package:echo_mobile/preview/sample_link_directory.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:echo_mobile/features/listening/listening_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../tool/listening_preview.dart';

void main() {
  testWidgets('a phone can open Listen Together before pairing with a PC', (
    tester,
  ) async {
    const events = MethodChannel('app.echo.platform/listening/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(events, null));
    final remote = RemoteController();
    addTearDown(remote.dispose);
    final directory = SampleLinkDirectory();
    addTearDown(directory.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DevicesPane(
              directory: directory,
              remote: remote,
              services: LinkHubServices(listening: ListeningRooms.device),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.scrollUntilVisible(find.text('一起听歌'), 200);
    await tester.tap(find.text('一起听歌'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ListeningPage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('room track, leave, rejoin and disconnect use the same session', (
    tester,
  ) async {
    final service = SampleListeningRooms();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: ListeningPage(service: service),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Teardrop'), findsOneWidget);
    await tester.tap(find.text('离开'));
    await tester.pumpAndSettle();
    expect(find.text('公开房间'), findsOneWidget);
    await tester.tap(find.text('Evening listening'));
    await tester.pumpAndSettle();
    expect(find.text('Teardrop'), findsOneWidget);
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    expect(find.text('服务器地址或邀请码'), findsOneWidget);
  });
}
