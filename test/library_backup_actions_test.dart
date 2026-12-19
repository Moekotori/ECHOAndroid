import 'package:echo_mobile/features/settings/library_backup_actions.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('备份先预览，取消不写入，确认后才恢复偏好', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'pickLibraryBackup' => {
          'playlists': 2,
          'favorites': 3,
          'history': 5,
          'missing': 1,
          'settings': 1,
        },
        'restoreLibraryBackup' => {
          'settings': {'keepOutro': true},
          'missing': 1,
        },
        'discardLibraryBackup' => null,
        _ => throw StateError(call.method),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final settings = SettingsController();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScope(
          settings: settings,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => restoreLibraryBackup(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    for (final confirm in [false, true]) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 个歌单、3 首收藏和 5 条听歌记录'), findsOneWidget);
      expect(calls.last, 'pickLibraryBackup');
      expect(settings.flag('keepOutro'), isFalse);
      await tester.tap(confirm ? find.byType(FilledButton) : find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        calls.last,
        confirm ? 'restoreLibraryBackup' : 'discardLibraryBackup',
      );
      expect(settings.flag('keepOutro'), confirm);
    }
  });
}
