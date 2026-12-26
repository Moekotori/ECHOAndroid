import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/headphone/headphone_brand_page.dart';
import 'package:echo_mobile/features/headphone/headphone_browser.dart';
import 'package:echo_mobile/features/headphone/headphone_catalog_scope.dart';
import 'package:echo_mobile/features/headphone/headphone_correction_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Models implements HeadphoneCatalog {
  static const sony = (id: 'sony', name: 'Sony', productCount: 13);
  static const presets = [
    HeadphonePreset(
      source: HeadphoneCatalogSource.autoEq,
      id: 'p',
      model: 'WH-1000XM5',
      author: 'AutoEq',
      preampDb: -4,
      filterCount: 10,
      configuration: '',
    ),
  ];
  final reads = <(HeadphoneCatalogSource, String?, String)>[];

  @override
  Future<HeadphoneCatalogResult> search(
    HeadphoneCatalogSource source, {
    String query = '',
    String? brandId,
    bool refresh = false,
  }) async {
    if (brandId == null && query.isEmpty) {
      return const HeadphoneCatalogResult(brands: [sony], products: []);
    }
    reads.add((source, brandId, query));
    if (reads.length == 1) throw StateError('offline');
    return HeadphoneCatalogResult(
      brands: const [],
      products: [
        const HeadphoneProduct(
          id: 'wh',
          name: 'WH-1000XM5',
          brand: 'Sony',
          presets: presets,
          subtype: 'over-ear',
        ),
        if (brandId != null)
          for (var i = 1; i <= 12; i++)
            HeadphoneProduct(
              id: 'iem$i',
              name: 'IER-M$i',
              brand: 'Sony',
              presets: presets,
              subtype: 'in-ear',
            ),
      ],
    );
  }
}

void main() {
  Future<void> mount(WidgetTester t, _Models catalog, Widget child) async {
    final s = SettingsController(initial: {'usbExclusive': false});
    final player = PlayerController();
    addTearDown(s.dispose);
    addTearDown(player.dispose);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      SettingsScope(
        settings: s,
        child: HeadphoneCatalogScope(
          catalog: catalog,
          child: PlayerScope(
            player: player,
            child: MaterialApp(
              localizationsDelegates: appLocalizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              theme: echoTheme(Brightness.light),
              home: Scaffold(body: child),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('brand retry and type recovery keep the compact model query', (
    t,
  ) async {
    final data = _Models();
    final browser = HeadphoneBrowser(data);
    addTearDown(browser.dispose);
    await mount(
      t,
      data,
      HeadphoneBrandPage(
        browser: browser,
        source: HeadphoneCatalogSource.autoEq,
        brand: _Models.sony,
      ),
    );
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    await t.tap(find.text('入耳').first);
    await t.enterText(find.byType(TextField), 'wh1000xm5');
    await t.pumpAndSettle();
    await t.tap(find.text('查看全部类型'));
    await t.pumpAndSettle();
    expect(find.text('WH-1000XM5', findRichText: true), findsOneWidget);
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      'wh1000xm5',
    );
    await t.enterText(find.byType(TextField), 'not found');
    await t.pumpAndSettle();
    await t.tap(find.text('清除搜索'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(data.reads.length, 2);
    expect(data.reads.first, data.reads.last);
  });

  testWidgets('a failed model search can retry the same source and term', (
    t,
  ) async {
    final data = _Models();
    await mount(t, data, const HeadphoneCorrectionPage());
    await t.enterText(find.byType(TextField), 'wh1000');
    await t.pump(const Duration(milliseconds: 250));
    await t.pumpAndSettle();
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(data.reads, [
      for (var i = 0; i < 2; i++)
        (HeadphoneCatalogSource.autoEq, null, 'wh1000'),
    ]);
    expect(
      find.textContaining('WH-1000XM5', findRichText: true),
      findsOneWidget,
    );
  });
}
