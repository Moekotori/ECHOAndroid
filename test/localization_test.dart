import 'dart:convert';
import 'dart:io';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/theme_preset_catalog.dart';
import 'package:echo_mobile/features/history/history_format.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/features/settings/theme_gallery_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Theme;

void main() {
  test('every supported locale translates the same ARB messages', () {
    Map<String, dynamic> messages(String locale) {
      final arb = File('lib/l10n/app_$locale.arb');
      final data = jsonDecode(arb.readAsStringSync()) as Map<String, dynamic>;
      expect(data['@@locale'], locale, reason: arb.path);
      return Map.of(data)..removeWhere((key, _) => key.startsWith('@'));
    }

    final template = messages('en');
    for (final locale in AppLocalizations.supportedLocales) {
      final tag = locale.toLanguageTag().replaceAll('-', '_');
      final translations = messages(tag);
      expect(
        template.keys.toSet().difference(translations.keys.toSet()),
        isEmpty,
        reason: '$tag missing messages',
      );
      expect(
        translations.keys.toSet().difference(template.keys.toSet()),
        isEmpty,
        reason: '$tag unknown messages',
      );
      for (final entry in translations.entries) {
        expect(
          entry.value is String && (entry.value as String).trim().isNotEmpty,
          isTrue,
          reason: '$tag · ${entry.key}',
        );
      }
    }
  });

  test('theme names and PC upsampling follow the selected locale', () async {
    for (final (tag, theme, pcm) in [
      ('en', 'Afterglow', 'Source rate'),
      ('zh', '荧屏余辉', '源采样率'),
      ('zh-Hant', '螢屏餘輝', '來源取樣率'),
      ('ja', '残光スクリーン', '入力サンプルレート'),
    ]) {
      final l10n = await AppLocalizations.delegate.load(appLocale(tag)!);
      expect(themePresetName(l10n, 'phosphor'), theme);
      expect(l10n.pcSrcInput, pcm);
      for (final preset in themePresets) {
        expect(
          themePresetName(l10n, preset.id),
          isNot(l10n.themePresetDefault),
          reason: '$tag · ${preset.id}',
        );
      }
    }
  });

  test('normalizes legacy and unavailable language preferences', () {
    for (final (saved, expected) in [
      ('简体中文', 'zh'),
      ('English', 'en'),
      ('跟随系统', 'system'),
      ('繁體中文', 'zh-Hant'),
      ('EN_gb', 'en'),
      ('zh_TW', 'zh-Hant'),
      ('zh-Hant', 'zh-Hant'),
      (' ZH_hAnT_HK ', 'zh-Hant'),
      ('zh-Hans-HK', 'zh'),
      ('日本語', 'ja'),
      ('ja_JP', 'ja'),
      ('xx-XX', 'system'),
    ]) {
      final controller = SettingsController(initial: {'language': saved});
      expect(controller.look.language, expected);
      controller.dispose();
    }
  });

  test('canonicalizes language on both preference write paths', () async {
    final store = MemorySettingsStore();
    final settings = await SettingsController.load(store);
    addTearDown(settings.dispose);

    settings.set('language', 'EN-gb');
    await settings.flush();
    expect((await store.load())['language'], 'en');

    settings.setAll({'language': 'zh-Hant-TW'});
    await settings.flush();
    expect((await store.load())['language'], 'zh-Hant');
  });

  test('resolves Traditional Chinese from system script or region', () {
    const traditional = Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
    );
    const simplified = Locale('zh');
    for (final (system, expected) in const [
      (Locale('zh', 'TW'), traditional),
      (Locale('zh', 'HK'), traditional),
      (Locale('zh', 'MO'), traditional),
      (Locale('zh', 'CN'), simplified),
      (Locale('zh', 'SG'), simplified),
      (traditional, traditional),
      (
        Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
          countryCode: 'HK',
        ),
        simplified,
      ),
    ]) {
      expect(
        resolveAppLocale([system], AppLocalizations.supportedLocales),
        expected,
      );
    }
  });

  testWidgets('language changes in place and persists as a locale tag', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = MemorySettingsStore();
    final settings = await SettingsController.load(store);
    addTearDown(settings.dispose);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump();
    }

    Future<void> tapSettingsRow(String label) async {
      final row = find.text(label).last;
      // Scroll past the floating player dock, which overlays the list.
      await Scrollable.ensureVisible(tester.element(row), alignment: .3);
      await step();
      await tester.tap(row.hitTestable());
      await step();
    }

    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    await tester.tap(find.bySemanticsLabel('设置'));
    await step();
    await tapSettingsRow('外观');
    await tapSettingsRow('语言');
    await tester.tap(find.text('English'));
    await step();
    await step();
    expect(find.text('Appearance'), findsWidgets);
    expect(find.text('Language'), findsOneWidget);
    expect(find.bySemanticsLabel('Settings'), findsWidgets);
    await settings.flush();
    expect((await store.load())['language'], 'en');

    await tapSettingsRow('Language');
    await tester.tap(find.text('繁體中文'));
    await step();
    await step();
    expect(find.text('外觀'), findsWidgets);
    expect(find.text('語言'), findsOneWidget);
    expect(find.bySemanticsLabel('設定'), findsWidgets);
    await settings.flush();
    expect((await store.load())['language'], 'zh-Hant');
    expect(
      historyBucketLabel(
        tester.element(find.text('語言')),
        ListeningRange.week,
        DateTime(2026, 12, 1),
      ),
      '週二',
    );

    await tapSettingsRow('語言');
    await tester.tap(find.text('跟隨系統').hitTestable().last);
    await step();
    await step();
    expect(find.text('语言'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'HK')];
    await step();
    expect(find.text('語言'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
    await step();
    expect(find.text('Language'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await step();
    expect(find.text('语言'), findsOneWidget);

    await tapSettingsRow('语言');
    await tester.tap(find.text('日本語'));
    await step();
    await step();
    expect(find.text('外観'), findsWidgets);
    expect(find.text('言語'), findsOneWidget);
    expect(find.bySemanticsLabel('設定'), findsWidgets);
    final japaneseContext = tester.element(find.text('言語'));
    expect(Localizations.localeOf(japaneseContext), const Locale('ja'));
    expect(
      Theme.of(japaneseContext).textTheme.bodyMedium?.fontFamilyFallback,
      isEmpty,
    );
    final japanese = japaneseContext.l10n;
    expect(japanese.trackCount(1234), '1,234 曲');
    expect(japanese.formatMinutes(65), '1 時間 5 分');
    await settings.flush();
    expect((await store.load())['language'], 'ja');

    await tapSettingsRow('言語');
    await tester.tap(find.text('システム設定に従う').hitTestable().last);
    await step();
    await step();
    expect(find.text('语言'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    await step();
    expect(find.text('言語'), findsOneWidget);
  });
}
