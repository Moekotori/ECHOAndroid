import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/playback_dsp_binding.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/sound_presets/sound_preset_families.dart';
import 'package:echo_mobile/features/sound_presets/sound_presets_page.dart';
import 'package:echo_mobile/features/sound_presets/sound_wave.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('每个预设都归入且只归入一个分组', () {
    final grouped = [for (final list in soundPresetFamilies.values) ...list];
    expect(grouped.toSet(), PlaybackSoundPreset.values.toSet());
    expect(grouped.length, PlaybackSoundPreset.values.length);
  });

  test('示意波形在范围内', () {
    for (final p in PlaybackSoundPreset.values) {
      for (var i = 0; i <= 40; i++) {
        for (final t in [0.0, 1.3, 7.9]) {
          final (l, r) = soundPresetWave(p, i / 40, t);
          expect(l.abs(), lessThanOrEqualTo(1.2), reason: p.id);
          if (r != null) expect(r.abs(), lessThanOrEqualTo(1.2));
        }
      }
    }
  });

  testWidgets('点选预设即开启，关闭开关保留选择，按住对比临时旁路', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController();
    final player = PlayerController();
    const methods = MethodChannel('app.echo.platform/playback');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    final binding = PlaybackDspBinding(settings, LocalPlayback.device!);
    addTearDown(settings.dispose);
    addTearDown(player.dispose);
    addTearDown(binding.dispose);
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      PlayerScope(
        player: player,
        child: SettingsScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            // 波形在生效时一直在动；关掉动画让 pumpAndSettle 能结束。
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const SoundPresetsPage(),
          ),
        ),
      ),
    );
    await settle();
    expect(find.text('Bit-Perfect 下音效不生效'), findsOneWidget);
    expect(find.text('音色'), findsOneWidget);

    // 被 Bit-Perfect 旁路时只记下选择。
    final ringMod = find.text('金属调制');
    expect(ringMod, findsNothing);
    await tester.scrollUntilVisible(
      ringMod,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(ringMod.hitTestable());
    await settle();
    expect(settings.text('soundPreset'), 'ringmod');
    expect(settings.flag('soundPresetOn'), isFalse);
    expect(calls.last.arguments['soundPreset'], isNull);

    // 不再旁路后，点选即开启。
    settings.set('bitPerfect', false);
    await settle();
    final vocal = find.text('清晰人声');
    await tester.scrollUntilVisible(
      vocal,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(vocal.hitTestable());
    await settle();
    expect(settings.flag('soundPresetOn'), isTrue);
    expect(calls.last.method, 'setPlaybackDsp');
    expect(calls.last.arguments['soundPreset'], 'vocal');
    expect(calls.last.arguments['bitPerfect'], isFalse);

    // 按住对比时发出无音效，松手恢复。
    final hold = find.text('按住对比');
    await tester.scrollUntilVisible(
      hold,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final gesture = await tester.startGesture(tester.getCenter(hold));
    await settle();
    expect(settings.soundPresetAuditionBypass, isTrue);
    expect(calls.last.arguments['soundPreset'], isNull);
    await gesture.up();
    await settle();
    expect(settings.soundPresetAuditionBypass, isFalse);
    expect(calls.last.arguments['soundPreset'], 'vocal');

    // 顶栏开关只管开关，选择保留。
    await tester.tap(find.byType(EchoSwitch));
    await settle();
    expect(settings.flag('soundPresetOn'), isFalse);
    expect(settings.text('soundPreset'), 'vocal');
    expect(calls.last.arguments['soundPreset'], isNull);
  });

  testWidgets('动画开着时波形持续绘制，离开页面不留旁路', (tester) async {
    final settings = SettingsController()
      ..setAll({'bitPerfect': false, 'soundPresetOn': true});
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SoundPresetsPage(),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    settings.soundPresetAuditionBypass = true;
    await tester.pumpWidget(const SizedBox());
    expect(settings.soundPresetAuditionBypass, isFalse);
  });
}
