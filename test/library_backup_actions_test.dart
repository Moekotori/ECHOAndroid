import 'package:echo_mobile/features/settings/library_backup_actions.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('恢复预览默认保留冲突，只有明确选择才另存规则或采用书签名', (tester) async {
    final settings = SettingsController();
    addTearDown(settings.dispose);
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final writes = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickLibraryBackup') {
        return {
          'session': 'conflict',
          'ruleConflicts': 1,
          'pointConflicts': 2,
          'hidden': 1,
          'ratings': 3,
          'skipped': 3,
        };
      }
      if (call.method == 'restoreLibraryBackup') {
        writes.add(call.arguments);
        return {'missing': 0};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
    for (final keep in [true, false]) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本机评分 3 项'), findsOneWidget);
      expect(find.textContaining('2 个相同位置'), findsOneWidget);
      expect(find.text('保留本机内容'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      if (!keep) {
        await tester.tap(find.text('保留本机内容'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('另存为新歌单').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(CheckboxListTile));
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(writes.last, {
        'session': 'conflict',
        if (!keep) ...{'ruleAction': 'copy', 'replaceLabels': true},
      });
    }
  });

  testWidgets('文件权限重选更新预览，使用同一备份确认恢复', (tester) async {
    final settings = SettingsController();
    addTearDown(settings.dispose);
    const channel = MethodChannel('app.echo.platform/library');
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'pickLibraryBackup') {
        expect(call.arguments, {'session': 's1'});
      }
      return switch (call.method) {
        'pickLibraryBackup' => {
          'session': 's1',
          'playlists': 1,
          'unavailableFiles': 3,
          'clips': 2,
          'lyrics': 1,
          'albums': 1,
        },
        'relinkBackupFolder' => {
          'session': 's1',
          'playlists': 2,
          'unavailableFiles': 0,
          'clips': 2,
          'lyrics': 1,
          'albums': 1,
        },
        'restoreLibraryBackup' => {
          'settings': {'keepOutro': true},
          'missing': 0,
        },
        _ => throw StateError(call.method),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 个 A–B 片段'), findsOneWidget);
    expect(find.textContaining('3 个文件'), findsOneWidget);
    await tester.tap(find.text('重新选择文件夹'));
    await tester.pumpAndSettle();
    expect(calls, ['pickLibraryBackup', 'relinkBackupFolder']);
    expect(find.textContaining('3 个文件'), findsNothing);
    expect(find.textContaining('2 个歌单'), findsOneWidget);
    expect(settings.flag('keepOutro'), isFalse);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(calls.last, 'restoreLibraryBackup');
    expect(settings.flag('keepOutro'), isTrue);
  });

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
