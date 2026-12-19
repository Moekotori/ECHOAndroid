import 'dart:async';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/duo/duo_display.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/home/side_menu.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'home menu opens a single display route, restores home, and can start again',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const playback = MethodChannel('app.echo.platform/playback');
      const events = EventChannel('app.echo.platform/playback/state');
      final calls = <String>[];
      final settings = await SettingsController.load(
        MemorySettingsStore({'onboarded': true}),
      );
      await tester.binding.setSurfaceSize(const Size(833, 468));
      tester.platformDispatcher.localesTestValue = const [Locale('zh')];
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      messenger.setMockMethodCallHandler(playback, (call) async {
        if (call.method == 'queueSnapshot') return {'revision': 0, 'items': []};
        return null;
      });
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
        final type = (raw as Map)['type'] as String;
        calls.add(type);
        if (type == 'status') return {'available': true};
        return true;
      });
      addTearDown(() async {
        messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
        messenger.setMockMethodCallHandler(playback, null);
        messenger.setMockStreamHandler(events, null);
        tester.platformDispatcher.clearLocalesTestValue();
        await tester.binding.setSurfaceSize(null);
        settings.dispose();
      });
      Future<void> step() async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      Future<void> send(String type, int id, [String? reason]) async {
        final ack = Completer<Object?>();
        await messenger.handlePlatformMessage(
          duoBridge.name,
          duoBridge.codec.encodeMessage({
            'type': type,
            'engineId': id,
            'reason': reason,
          }),
          (data) => ack.complete(duoBridge.codec.decodeMessage(data)),
        );
        expect(await ack.future, true);
        await step();
      }

      await tester.pumpWidget(EchoApp(settings: settings));
      await step();
      expect(calls, ['status']);
      for (final id in [1, 2]) {
        await tester.tap(find.bySemanticsLabel('菜单'));
        await step();
        expect(find.byType(SideMenu), findsOneWidget);
        final entry = find.text('双屏歌词');
        expect(entry.hitTestable(), findsOneWidget);
        await tester.tap(entry);
        await step();
        expect(find.byType(DuoDisplay), findsNothing);
        expect(calls.where((c) => c == 'start'), hasLength(id));
        await send('ready', id);
        expect(find.byType(DuoDisplay), findsOneWidget);
        expect(find.text('等待播放'), findsOneWidget);
        if (id == 1) {
          await tester.binding.handlePopRoute();
          await step();
          expect(calls.last, 'exit');
          expect(find.byType(DuoDisplay), findsNothing);
        }
        // A release after system Back and a lower-panel exit both return home.
        await send('detached', id, 'exit');
        expect(calls.where((c) => c == 'exit'), hasLength(1));
        expect(find.byType(DuoDisplay), findsNothing);
        expect(find.bySemanticsLabel('菜单'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await step();
      expect(tester.takeException(), isNull);
    },
  );
}
