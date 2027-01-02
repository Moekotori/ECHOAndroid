import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/licenses/license_catalog.dart';
import 'package:echo_mobile/features/settings/diagnostic_logs_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Capture implements DiagnosticCapture {
  bool on = false;
  final calls = <String>[];

  @override
  Future<bool> enabled() async => on;

  @override
  Future<bool> setEnabled(bool enabled) async {
    calls.add('set $enabled');
    return on = enabled;
  }

  @override
  Future<bool> export() async {
    calls.add('export');
    return true;
  }

  @override
  Future<void> clear() async {
    calls.add('clear');
    on = false;
  }
}

void main() {
  testWidgets('诊断日志页：开关记录、导出、清除后回到未记录', (tester) async {
    final capture = _Capture();
    final settings = SettingsController();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: DiagnosticLogsPage(capture: capture),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<EchoSwitch>(find.byType(EchoSwitch)).value, isFalse);

    await tester.tap(find.text('记录诊断日志'));
    await tester.pumpAndSettle();
    expect(tester.widget<EchoSwitch>(find.byType(EchoSwitch)).value, isTrue);
    expect(find.text('记录中，24 小时后自动停止'), findsOneWidget);

    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除记录'));
    await tester.pumpAndSettle();
    expect(capture.calls, ['set true', 'export', 'clear']);
    expect(tester.widget<EchoSwitch>(find.byType(EchoSwitch)).value, isFalse);
    expect(find.text('记录中，24 小时后自动停止'), findsNothing);
  });

  testWidgets('许可目录：随附组件排在前面并带许可证标识，其余依赖按名称排序', (tester) async {
    LicenseRegistry.addLicense(() async* {
      yield const LicenseEntryWithLineBreaks(['zeta'], 'Z license');
      yield const LicenseEntryWithLineBreaks(['Alpha'], 'A license');
    });
    final catalog = (await tester.runAsync(
      () => loadLicenseCatalog(android: false),
    ))!;
    expect(catalog.bundled.map((c) => c.name), [
      'ECHO Mobile',
      'ECHOAndroid',
      'AutoEq',
      'JIZURA',
    ]);
    expect(catalog.bundled.first.license, 'GPL-3.0-only');
    expect(
      catalog.bundled.first.entries.single.paragraphs.first.text,
      contains('GNU GENERAL PUBLIC LICENSE'),
    );
    expect(catalog.bundled[1].license, 'AGPL-3.0-only');
    expect(catalog.bundled.last.license, 'MIT');
    final names = catalog.packages.map((c) => c.name).toList();
    expect(names.indexOf('Alpha'), lessThan(names.indexOf('zeta')));
    expect(names, isNot(contains('FFmpeg')));
  });
}
