import 'package:echo_mobile/features/connect/wifi_receive_page.dart';
import 'package:echo_mobile/features/library/ios_library_sources.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const audioMethods = MethodChannel('app.echo.platform/ios-audio-files');
  const audioEvents = EventChannel('app.echo.platform/ios-audio-files/state');
  const wifiMethods = MethodChannel('app.echo.platform/wifi-transfer');
  const wifiEvents = EventChannel('app.echo.platform/wifi-transfer/state');

  Widget app(Widget home) => MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('en')],
    localizationsDelegates: appLocalizationDelegates,
    home: home,
  );

  testWidgets('iOS Files library can import and select an on-device track', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    final refreshed = <String>[];
    messenger.setMockMethodCallHandler(audioMethods, (call) async {
      calls.add(call);
      return switch (call.method) {
        'supported' => true,
        'importFiles' => 1,
        'importLyrics' => true,
        _ => null,
      };
    });
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      audioEvents,
      MockStreamHandler.inline(
        onListen: (_, value) {
          sink = value;
        },
      ),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(audioMethods, null);
      messenger.setMockStreamHandler(audioEvents, null);
    });
    await tester.pumpWidget(
      app(
        IosLibrarySources(
          service: const IosAudioFiles(),
          computer: const Text('Remote library'),
          onLyricsChanged: refreshed.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    sink.success({'tracks': <Object?>[]});
    await tester.pump();
    await tester.tap(find.text('Import audio from Files'));
    await tester.pump();
    expect(calls.last.method, 'importFiles');
    sink.success({
      'tracks': [
        {'id': 'device-track', 'title': 'Piano'},
      ],
    });
    await tester.pump();
    await tester.tap(find.text('Piano'));
    await tester.pump();
    expect(calls.last.method, 'play');
    expect(calls.last.arguments, {'id': 'device-track'});
    sink.success({
      'recent': ['device-track'],
    });
    sink.success({
      'favorites': ['device-track'],
    });
    await tester.pumpAndSettle();
    expect(find.text('Piano'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is DropdownButton),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recently played').last);
    await tester.pumpAndSettle();
    expect(find.text('Piano'), findsOneWidget);
    await tester.longPress(find.text('Piano'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import lyrics file'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'importLyrics');
    expect(calls.last.arguments, {'id': 'device-track'});
    expect(refreshed, ['device-track']);
    sink.success({
      'tracks': [
        {'id': 'device-track', 'title': 'Piano', 'hasSelectedLyrics': true},
      ],
      'recent': ['device-track'],
    });
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Piano'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use automatic lyrics'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'clearLyricsSelection');
    expect(calls.last.arguments, {'id': 'device-track'});
    expect(refreshed, ['device-track', 'device-track']);
    await tester.tap(find.text('Computer'));
    await tester.pumpAndSettle();
    expect(find.text('Remote library'), findsOneWidget);
  });

  testWidgets('Wi-Fi screen opens, starts, and stops the receiver', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(wifiMethods, (call) async {
      calls.add(call);
      return null;
    });
    late MockStreamHandlerEventSink sink;
    var cancelled = false;
    messenger.setMockStreamHandler(
      wifiEvents,
      MockStreamHandler.inline(
        onListen: (_, value) {
          sink = value;
        },
        onCancel: (_) {
          cancelled = true;
        },
      ),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(wifiMethods, null);
      messenger.setMockStreamHandler(wifiEvents, null);
    });
    await tester.pumpWidget(
      app(const WifiReceivePage(transfer: WifiTransfer())),
    );
    await tester.pump();
    sink.success({'phase': 'idle', 'directory': 'Music'});
    await tester.pumpAndSettle();
    expect(find.text('Music'), findsOneWidget);
    final start = find.widgetWithText(FilledButton, 'Start receiving');
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), contains('start'));
    sink.success({
      'phase': 'running',
      'directory': 'Music',
      'address': 'http://127.0.0.1:40000/',
      'pairingCode': '001234',
    });
    await tester.pumpAndSettle();
    expect(find.text('001234'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Stop receiving'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'stop');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(cancelled, isTrue);
  });
}
