import 'dart:async';

import 'package:echo_mobile/features/settings/app_update_host.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Updates extends AppUpdates {
  final checks = <bool>[];
  final sources = <String?>[];
  final downloadDone = Completer<void>();
  Completer<AppRelease?>? pendingCheck;
  String? downloadSource;
  AppRelease? release = (
    version: '26.12.2',
    notes: 'Release notes',
    size: 2048,
  );
  int installs = 0;

  @override
  Future<AppRelease?> check({required bool manual, String? source}) async {
    checks.add(manual);
    sources.add(source);
    if (pendingCheck case final pending?) {
      pendingCheck = null;
      return pending.future;
    }
    return release;
  }

  @override
  Future<void> download(ValueChanged<int> progress, {String? source}) {
    downloadSource = source;
    progress(50);
    return downloadDone.future;
  }

  @override
  Future<bool> install() async => ++installs > 1;
}

Future<void> _start(
  WidgetTester tester,
  _Updates updates, {
  required bool auto,
  String Function()? source,
}) async {
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      builder: (_, child) => AppUpdateHost(
        navigator: navigator,
        platform: updates,
        autoEnabled: () => auto,
        source: source,
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: AppUpdatePanel()),
              ),
            ),
            child: const Text('About'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('manual checks still work when automatic checks are off', (
    tester,
  ) async {
    final updates = _Updates()..release = null;
    await _start(tester, updates, auto: false);
    expect(updates.checks, isEmpty);
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(updates.checks, [true]);
    expect(find.text('You’re up to date.'), findsOneWidget);
  });

  testWidgets(
    'startup offers the release and preserves the download across dismissal and permission retry',
    (tester) async {
      final updates = _Updates();
      await _start(tester, updates, auto: true);
      expect(updates.checks, [false]);
      expect(find.text('Release notes'), findsOneWidget);
      await tester.tap(find.text('Download'));
      await tester.pump();
      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();
      updates.downloadDone.complete();
      await tester.pump();
      expect(updates.installs, 0);
      await tester.tap(find.text('About'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install'));
      await tester.pump();
      expect(find.textContaining('system settings'), findsOneWidget);
      await tester.tap(find.text('Install'));
      await tester.pump();
      expect(updates.installs, 2);
      expect(updates.checks, [false]);
    },
  );

  testWidgets('checks use the chosen source and switching it checks again', (
    tester,
  ) async {
    final updates = _Updates()..release = null;
    var source = 'github';
    await _start(tester, updates, auto: false, source: () => source);
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    source = 'ghfast';
    AppUpdateHost.recheck(tester.element(find.byType(AppUpdatePanel)));
    await tester.pumpAndSettle();
    expect(updates.sources, ['github', 'ghfast']);
    expect(updates.checks, [true, true]);
  });

  testWidgets('a proxy selected during the startup check is used next', (
    tester,
  ) async {
    final directCheck = Completer<AppRelease?>();
    final updates = _Updates()..pendingCheck = directCheck;
    var source = AppUpdates.directSource;
    await _start(tester, updates, auto: true, source: () => source);
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(AppUpdatePanel));
    source = 'ghfast';
    AppUpdateHost.recheck(context);
    source = 'gh-proxy-edgeone';
    AppUpdateHost.recheck(context);
    expect(updates.sources, [AppUpdates.directSource]);

    directCheck.completeError(PlatformException(code: 'check'));
    await tester.pumpAndSettle();
    expect(updates.sources, [AppUpdates.directSource, source]);
    expect(updates.checks, [false, true]);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Download'));
    await tester.pump();
    expect(updates.downloadSource, source);
    updates.downloadDone.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('verification failure never offers installation', (tester) async {
    final updates = _Updates();
    await _start(tester, updates, auto: true);
    await tester.tap(find.text('Download'));
    await tester.pump();
    updates.downloadDone.completeError(PlatformException(code: 'verification'));
    await tester.pumpAndSettle();
    expect(find.textContaining('failed verification'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    expect(updates.installs, 0);
  });

  testWidgets('About checks, downloads and installs in the same page', (
    tester,
  ) async {
    final updates = _Updates();
    await _start(tester, updates, auto: false);
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Download'));
    await tester.pump();
    expect(find.text('50%'), findsOneWidget);
    updates.downloadDone.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install'));
    await tester.pump();
    expect(updates.installs, 1);
    expect(updates.checks, [true]);
  });
}
