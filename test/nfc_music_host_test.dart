import 'package:echo_mobile/features/library/nfc_music_host.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'NFC write waits for confirmation and updates until read-back completes',
    (tester) async {
      const commands = MethodChannel('app.echo.platform/nfc-music');
      const events = EventChannel('app.echo.platform/nfc-music/state');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink state;
      messenger.setMockMethodCallHandler(commands, (call) async {
        calls.add(call);
        return call.method == 'supported' ? true : null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            state = sink;
          },
        ),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(commands, null);
        messenger.setMockStreamHandler(events, null);
      });
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: const [Locale('en')],
          navigatorKey: navigator,
          builder: (context, child) => NfcMusicHost(
            navigator: navigator,
            service: const NfcMusic(),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    NfcMusicHost.write(context, 'album', 'album-key', 'Album'),
                child: const Text('Write'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      state.success(null);
      await tester.pump();
      await tester.tap(find.text('Write'));
      await tester.pump();
      expect(calls.last.method, 'prepare');
      expect(calls.last.arguments, {
        'kind': 'album',
        'id': 'album-key',
        'label': 'Album',
      });
      state.success({'phase': 'Overwrite', 'label': 'Album'});
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm replacement'));
      await tester.pump();
      expect(calls.last.method, 'approve');
      state.success({'phase': 'Verify', 'label': 'Album'});
      await tester.pumpAndSettle();
      expect(
        find.text('Remove the tag and tap it again to verify.'),
        findsOneWidget,
      );
      state.success({'phase': 'Success', 'label': 'Album'});
      await tester.pumpAndSettle();
      expect(find.text('Tag verified and saved.'), findsOneWidget);
    },
  );
}
