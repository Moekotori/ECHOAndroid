import 'dart:async';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/player/usb_volume_hud.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('USB 音量键回显音量，bit-perfect 时提示去 DAC 上调，随后收起', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final events = StreamController<UsbVolumeKeyEvent>();
    addTearDown(events.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        builder: (context, child) =>
            UsbVolumeHud(events: events.stream, child: child!),
        home: const Scaffold(),
      ),
    );

    events.add(const UsbVolumeKeyEvent(db: -12));
    await tester.pumpAndSettle();
    expect(find.text('−12'), findsOneWidget);
    expect(find.text('dB'), findsOneWidget);
    expect(find.bySemanticsLabel('USB 音量 −12 dB'), findsOneWidget);

    // 已在 0 dB 再按加：数值不变，轨道回弹后静止。
    events.add(const UsbVolumeKeyEvent(db: 0));
    await tester.pumpAndSettle();
    events.add(const UsbVolumeKeyEvent(db: 0));
    await tester.pumpAndSettle();
    expect(find.text('0'), findsOneWidget);

    events.add(const UsbVolumeKeyEvent(db: -60, muted: true));
    await tester.pumpAndSettle();
    expect(find.text('已静音'), findsOneWidget);

    events.add(const UsbVolumeKeyEvent(locked: true));
    await tester.pumpAndSettle();
    expect(find.text('Bit-perfect'), findsOneWidget);
    expect(find.text('信号原样输出，请在 DAC 上调音量'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Bit-perfect'), findsNothing);
  });
}
