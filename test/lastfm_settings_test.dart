import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/settings/lastfm_settings_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const methods = MethodChannel('app.echo.platform/scrobble');
  const events = EventChannel('app.echo.platform/scrobble/status');
  const links = MethodChannel('app.echo.platform/links');
  const authorized = {
    'enabled': true,
    'connected': true,
    'username': 'listener',
    'nowPlaying': true,
    'scrobble': false,
    'loveSync': true,
    'loveSynced': 3,
    'lovePending': 2,
    'trackTitle': 'Winter',
    'trackArtist': 'ECHO',
    'playedSeconds': 22,
    'thresholdSeconds': 30,
  };

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(450, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = SettingsController();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: [Locale('en')],
          localizationsDelegates: appLocalizationDelegates,
          home: LastFmSettingsPage(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'replays account state and exposes independent settings and import',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return null;
      });
      late MockStreamHandlerEventSink sink;
      var subscribed = 0;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, value) {
            subscribed++;
            sink = value;
          },
        ),
      );
      final parent = const ScrobbleAccounts().status.listen((_) {});
      addTearDown(() async {
        await parent.cancel();
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockStreamHandler(events, null);
      });

      await tester.pump();
      sink.success({'lastfm': authorized});
      await tester.pump();
      await openPage(tester);
      expect(subscribed, 1);
      expect(find.text('Connected as listener'), findsOneWidget);
      expect(find.textContaining('3 synced · 2 pending'), findsOneWidget);
      expect(find.textContaining('22/30 s'), findsOneWidget);
      expect(
        tester
            .widgetList<EchoSwitch>(find.byType(EchoSwitch))
            .map((s) => s.value),
        [true, true, true, false],
      );

      final nowPlaying = tester
          .widgetList<EchoSwitch>(find.byType(EchoSwitch))
          .elementAt(2);
      nowPlaying.onChanged!(false);
      await tester.pump();
      expect(calls.single.arguments, {
        'option': 'nowPlaying',
        'enabled': false,
      });

      await tester.tap(find.text('Import'));
      await tester.pump();
      expect(calls.last.method, 'importLastFm');
      sink.success({
        'lastfm': {
          ...authorized,
          'importPhase': 'running',
          'importingPlayCounts': true,
          'processed': 42,
        },
      });
      await tester.pump();
      expect(find.textContaining('Importing play counts · 42'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(calls.last.method, 'cancelLastFmImport');
    },
  );

  testWidgets(
    'starts authorization without asking for application credentials',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return call.method == 'beginLastFm'
            ? 'https://www.last.fm/api/auth/'
            : null;
      });
      messenger.setMockMethodCallHandler(links, (call) async => true);
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, value) {
          sink = value;
        }),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockMethodCallHandler(links, null);
        messenger.setMockStreamHandler(events, null);
      });
      await openPage(tester);
      sink.success({
        'lastfm': {'enabled': true, 'nowPlaying': true, 'scrobble': true},
      });
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pump();
      expect(calls.single.method, 'beginLastFm');
      expect(calls.single.arguments, isNull);
      sink.success({
        'lastfm': {'enabled': true, 'authorizing': true},
      });
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(calls.last.method, 'finishLastFm');
      expect(calls.last.arguments, {'automatic': true});
    },
  );
}
