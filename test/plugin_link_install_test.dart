import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_controller.dart';
import 'package:echo_mobile/features/plugins/plugins_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('link install previews the package and requires confirmation', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/plugins');
    const events = MethodChannel('app.echo.platform/plugins/state');
    const url = 'https://example.com/extension.zip';
    const replacement = 'https://example.com/updated.zip';
    final bytes = Uint8List.fromList([1, 2, 3]);
    final updated = Uint8List.fromList([4, 5, 6]);
    final previewUrls = <String>[];
    final installs = <Uint8List>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'start':
          return {'loaded': true, 'plugins': []};
        case 'previewPackageLink':
          previewUrls.add(call.arguments['url'] as String);
          return {
            'bytes': previewUrls.last == replacement ? updated : bytes,
            'host': 'cdn.example.com',
            'id': 'demo.extension',
            'name': 'Demo extension',
            'version': '1.2.0',
            'requested': ['network'],
          };
        case 'installLinkedPackage':
          installs.add(call.arguments['bytes'] as Uint8List);
      }
      return null;
    });
    final player = PlayerController();
    final controller = PluginController(
      player: player,
      runtime: AndroidPluginRuntime(),
    );
    await controller.start();
    addTearDown(() {
      controller.dispose();
      player.dispose();
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    await tester.pumpWidget(
      PluginScope(
        controller: controller,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PluginsPage(onBack: null),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openLinkInstaller() async {
      await tester.tap(find.text('Add plugin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install from link'));
      await tester.pumpAndSettle();
    }

    Future<void> preview(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download and preview'));
      await tester.pumpAndSettle();
    }

    await openLinkInstaller();
    await preview('http://example.com/extension.zip');
    expect(previewUrls, isEmpty);
    expect(
      find.text('Enter a direct HTTPS link to the plugin ZIP.'),
      findsOneWidget,
    );
    await preview(url);
    expect(previewUrls, [url]);
    expect(find.text('Demo extension'), findsOneWidget);
    expect(find.text('demo.extension · 1.2.0'), findsOneWidget);
    expect(find.text('cdn.example.com'), findsOneWidget);
    expect(find.textContaining('Network access'), findsOneWidget);
    expect(installs, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(installs, isEmpty);

    await openLinkInstaller();
    await preview(url);
    await tester.tap(find.text('Edit link'));
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(input.selection.textInside(input.text), url);
    expect(previewUrls, [url, url]);
    expect(installs, isEmpty);
    await preview(replacement);
    expect(installs, isEmpty);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(previewUrls, [url, url, replacement]);
    expect(installs, [updated]);
  });
}
