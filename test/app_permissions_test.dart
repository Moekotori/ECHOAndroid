import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_rows.dart';
import 'package:echo_mobile/features/settings/settings_tab.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Finder statusIn(String label, String status) => find.descendant(
    of: find.ancestor(
      of: find.text(label),
      matching: find.byType(SettingRowBody),
    ),
    matching: find.text(status),
  );

  testWidgets('权限页可重新申请，并在返回系统设置后刷新', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    var audio = false;
    var notifications = false;
    var audioRequests = 0;
    var notificationRequests = 0;
    var openedSettings = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'appPermissions':
          return {'audio': audio, 'notifications': notifications};
        case 'requestAudioAccess':
          audioRequests++;
          return audio = audioRequests == 2;
        case 'requestNotifications':
          notificationRequests++;
          return false;
        case 'openAppPermissions':
          openedSettings = true;
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController();
    final player = PlayerController();
    addTearDown(settings.dispose);
    addTearDown(player.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: const ConnectedDevice(
            name: null,
            sample: false,
            child: MaterialApp(
              locale: Locale('zh'),
              localizationsDelegates: appLocalizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SettingsTab()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('权限'));
    await tester.pumpAndSettle();
    final requestAudio = statusIn('音乐和音频', '申请授权');
    final requestNotifications = statusIn('通知', '申请授权');
    expect(statusIn('音乐和音频', '未授予'), findsOneWidget);
    expect(statusIn('通知', '未授予'), findsOneWidget);

    await tester.tap(requestAudio);
    await tester.pumpAndSettle();
    expect(statusIn('音乐和音频', '未授予'), findsOneWidget);
    await tester.tap(requestAudio);
    await tester.pumpAndSettle();
    expect(statusIn('音乐和音频', '已允许'), findsOneWidget);
    expect(requestAudio, findsNothing);

    await tester.tap(requestNotifications);
    await tester.pumpAndSettle();
    expect(notificationRequests, 1);
    expect(requestNotifications, findsOneWidget);
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    expect(openedSettings, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    notifications = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(statusIn('通知', '已允许'), findsOneWidget);
    expect(requestNotifications, findsNothing);
  });
}
