import 'dart:convert';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/home/home_page.dart';
import 'package:echo_mobile/features/home/home_section.dart';
import 'package:echo_mobile/features/lyrics/plugin_lyrics_appearance.dart';
import 'package:echo_mobile/features/plugins/plugin_appearance.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_detail_page.dart';
import 'package:echo_mobile/features/plugins/plugin_manifest.dart';
import 'package:echo_mobile/features/plugins/plugin_surface.dart';
import 'package:echo_mobile/features/plugins/plugin_widgets.dart';
import 'package:echo_mobile/features/plugins/plugins_page.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = 'echo.sample.custom-dashboard';

  Future<PluginController> sample({SettingsStore? store}) async {
    final player = PlayerController();
    final controller = PluginController(player: player, store: store);
    await controller.start();
    await controller.installExample();
    addTearDown(() {
      controller.dispose();
      player.dispose();
    });
    return controller;
  }

  test(
    'UI schema rejects cycles, missing actions and excessive depth',
    () async {
      final j =
          jsonDecode(
                await rootBundle.loadString(
                  'examples/plugins/custom-dashboard/echo-plugin.json',
                ),
              )
              as Map;
      final mobile = j['mobile'] as Map;
      expect(PluginManifest.parse(jsonEncode(mobile)).surfaces.length, 3);
      (mobile['actions'] as Map)['bad'] = {
        'type': 'sequence',
        'steps': ['bad'],
      };
      expect(
        () => PluginManifest.parse(jsonEncode(mobile)),
        throwsFormatException,
      );
      (mobile['actions'] as Map).remove('bad');
      (mobile['actions'] as Map).remove('toggle');
      expect(
        () => PluginManifest.parse(jsonEncode(mobile)),
        throwsFormatException,
      );
      (mobile['actions'] as Map)['toggle'] = {'type': 'toggle'};
      Object node = {'type': 'text', 'text': 'leaf'};
      for (var i = 0; i < 12; i++) {
        node = {
          'type': 'column',
          'children': [node],
        };
      }
      (mobile['surfaces'] as List)[0]['root'] = node;
      expect(
        () => PluginManifest.parse(jsonEncode(mobile)),
        throwsFormatException,
      );
    },
  );

  test(
    'grants, hiding and disabled state independently remove contributions',
    () async {
      final controller = await sample();
      expect(controller.surfaces('home'), isEmpty);
      await controller.enable(id, true);
      expect(controller.surfaces('home'), isEmpty);
      await controller.grant(id, 'ui.home', true);
      final entry = controller.surfaces('home').single;
      controller.setHidden(entry, true);
      expect(controller.surfaces('home'), isEmpty);
      controller.setHidden(entry, false);
      await controller.grant(id, 'ui.home', false);
      expect(controller.surfaces('home'), isEmpty);
      await controller.grant(id, 'ui.home', true);
      await controller.enable(id, false);
      expect(controller.surfaces('home'), isEmpty);
      expect(controller.surfaces('home', includeUnavailable: true).length, 1);
    },
  );

  test(
    'configuration import is atomic, persists and never transfers grants',
    () async {
      final store = MemorySettingsStore();
      final controller = await sample(store: store);
      controller.setValue(id, 'heading', 'Before');
      final preset = jsonDecode(controller.exportConfiguration()) as Map;
      (preset['plugins'] as Map)[id]['heading'] = 'After';
      (preset['plugins'] as Map)[id]['size'] = 100000;
      expect(
        () => controller.importConfiguration(jsonEncode(preset)),
        throwsFormatException,
      );
      expect(controller.values(controller.find(id)!)['heading'], 'Before');
      (preset['plugins'] as Map)[id]['size'] = 28;
      controller.importConfiguration(jsonEncode(preset));
      expect(controller.find(id)!.enabled, isFalse);
      expect(controller.find(id)!.grants, isEmpty);
      await controller.flush();
      final restored = await sample(store: store);
      expect(restored.values(restored.find(id)!)['heading'], 'After');
      expect(restored.values(restored.find(id)!)['size'], 28);
      expect(restored.find(id)!.grants, isEmpty);
    },
  );

  test(
    'appearance presets preserve intent and apply only after grants',
    () async {
      final controller = await sample();
      final theme = controller.appearanceOptions(AppearanceKind.theme).single;
      final style = controller
          .appearanceOptions(AppearanceKind.lyricsStyle)
          .single;
      final themeId = controller.appearanceKey(theme);
      final preset = jsonDecode(controller.exportConfiguration()) as Map;
      preset['appearance'] = {
        'theme': themeId,
        'lyricsStyle': controller.appearanceKey(style),
      };
      controller.importConfiguration(jsonEncode(preset));
      await controller.enable(id, true);
      expect(controller.activeAppearance(AppearanceKind.theme), isNull);
      expect(selectedPluginLyricsStyle(controller), isNull);
      await controller.grant(id, 'ui.theme', true);
      await controller.grant(id, 'ui.lyrics', true);
      controller.setValue(id, 'accent', '#CD90EF');
      final active = controller.activeAppearance(AppearanceKind.theme)!;
      expect(
        active.appearance.palette(
          Brightness.dark,
          controller.values(active.plugin),
        )['accent'],
        const Color(0xFFCD90EF),
      );
      expect(selectedPluginLyricsStyle(controller)?.anchor, .46);
      // 插件样式自带的渐变背景跟随参数里的强调色。
      expect(
        (selectedPluginLyricsStyle(controller)?.backdrop
                as PluginLyricsBackdrop?)
            ?.accent,
        const Color(0xFFCD90EF),
      );
      await controller.grant(id, 'ui.lyrics', false);
      expect(selectedPluginLyricsStyle(controller), isNull);
      await controller.enable(id, false);
      expect(controller.activeAppearance(AppearanceKind.theme), isNull);
      expect(controller.selectedAppearance(AppearanceKind.theme), themeId);
    },
  );

  testWidgets(
    'app applies palette and mixes native home sections with plugin cards',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.localesTestValue = const [Locale('zh')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(const EchoApp(preview: true));
      await tester.pump(const Duration(seconds: 1));
      final home = find.byType(HomePage);
      final controller = PluginScope.read(tester.element(home));
      await tester.runAsync(controller.installExample);
      await controller.enable(id, true);
      await controller.grant(id, 'ui.theme', true);
      await controller.grant(id, 'ui.home', true);
      final theme = controller.appearanceOptions(AppearanceKind.theme).single;
      controller.selectAppearance(
        AppearanceKind.theme,
        controller.appearanceKey(theme),
      );
      final card = controller.surfaceKey(controller.surfaces('home').single);
      controller.moveComponent('home', card, 1);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      final colors = EchoColors.of(tester.element(home));
      expect(
        colors.bg,
        colors.isDark ? const Color(0xFF140F20) : const Color(0xFFF6F2FB),
      );
      final greeting = find.byKey(ValueKey(HomeSection.greeting.key));
      final cardFinder = find.byKey(ValueKey(card));
      expect(
        tester.getTopLeft(greeting).dy,
        lessThan(tester.getTopLeft(cardFinder).dy),
      );
      controller.setComponentHidden(HomeSection.greeting.key, true);
      await controller.grant(id, 'ui.theme', false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(greeting, findsNothing);
      final regular = EchoColors.of(tester.element(home));
      expect(
        regular.bg,
        regular.isDark ? EchoColors.dark.bg : EchoColors.light.bg,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phone component protects metadata and transport, updates parameters and revokes live',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = (await tester.runAsync(sample))!;
      final library = SampleLibrary();
      controller.player.play(library.track('l8'), queue: library.local);
      await controller.enable(id, true);
      await controller.grant(id, 'ui.home', true);
      await tester.pumpWidget(
        MaterialApp(
          theme: echoTheme(Brightness.dark),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) =>
              PluginScope(controller: controller, child: child!),
          home: const Scaffold(
            body: SafeArea(child: PluginSlot(slot: 'home')),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining(library.track('l8').title), findsNothing);
      final play = find.widgetWithText(PluginButton, '播放 / 暂停 · Play');
      expect(tester.widget<PluginButton>(play).onTap, isNull);
      await controller.grant(id, 'playback.read', true);
      await controller.grant(id, 'playback.control', true);
      await tester.pump();
      expect(find.textContaining(library.track('l8').title), findsOneWidget);
      await tester.tap(play);
      await tester.pump();
      expect(controller.player.playing, isFalse);
      controller.setValue(id, 'heading', 'My card');
      await tester.pump();
      expect(find.text('My card'), findsOneWidget);
      await controller.grant(id, 'ui.home', false);
      await tester.pump();
      expect(find.text('My card'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('manager opens plugin details at phone size', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final controller = (await tester.runAsync(sample))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.dark),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) =>
            PluginScope(controller: controller, child: child!),
        home: const Scaffold(body: PluginsPage()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('未启用'), findsOneWidget);
    await tester.tap(find.text('添加插件'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('安装自定义示例'), findsOneWidget);
    await tester.tapAt(const Offset(195, 60));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('安装自定义示例'), findsNothing);
    await tester.tap(find.text('随心听 · Custom dashboard'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(find.text('启用插件'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
