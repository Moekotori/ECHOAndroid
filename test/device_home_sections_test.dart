import 'package:echo_mobile/features/home/device_home_sections.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('首页隐藏期间合并曲库通知，重新显示后读取一次', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const stream = EventChannel('app.echo.platform/library/home');
    const lib = MethodChannel('app.echo.platform/library');
    late MockStreamHandlerEventSink events;
    messenger.setMockStreamHandler(
      stream,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    final reads = <String>[];
    messenger.setMockMethodCallHandler(lib, (call) async {
      reads.add(call.method);
      if (call.method == 'homeFeed') return <String, List<dynamic>>{};
      if (call.method == 'pinnedPlaylists') return [];
      return null;
    });
    final player = PlayerController();
    final settings = SettingsController();
    final visible = ValueNotifier(true);
    addTearDown(() {
      messenger.setMockMethodCallHandler(lib, null);
      messenger.setMockStreamHandler(stream, null);
      visible.dispose();
      player.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => SettingsScope(
          settings: settings,
          child: PlayerScope(player: player, child: child!),
        ),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, on, child) => Offstage(
              offstage: !on,
              child: TickerMode(enabled: on, child: child!),
            ),
            child: DeviceHomeSections(
              library: LocalMusicLibrary.device!,
              openLibrary: () {},
              compose: (_, status) => status ?? const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, ['homeFeed', 'pinnedPlaylists']);
    reads.clear();
    visible.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(DeviceHomeSections), findsNothing);
    expect(
      find.byType(DeviceHomeSections, skipOffstage: false),
      findsOneWidget,
    );
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 9600));
      events.success(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }
    expect(reads, isEmpty);
    visible.value = true;
    await tester.pumpAndSettle();
    expect(reads, ['homeFeed', 'pinnedPlaylists']);
    reads.clear();
    events.success(null);
    await tester.pump();
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(reads, isEmpty, reason: '切出首页时取消正在等待的刷新');
    visible.value = true;
    await tester.pumpAndSettle();
    expect(reads, ['homeFeed', 'pinnedPlaylists']);
    reads.clear();
    visible.value = false;
    await tester.pump();
    visible.value = true;
    await tester.pumpAndSettle();
    expect(reads, isEmpty, reason: '隐藏期间没有变化时复用首页数据');
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    events.success(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, isEmpty);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(reads, ['homeFeed', 'pinnedPlaylists']);
    await tester.pumpWidget(const SizedBox());
  });
}
