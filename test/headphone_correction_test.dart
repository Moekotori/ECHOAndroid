import 'dart:convert';

import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/features/headphone/brand_index.dart';
import 'package:echo_mobile/features/headphone/correction_graph.dart';
import 'package:echo_mobile/features/headphone/correction_response.dart';
import 'package:echo_mobile/features/headphone/headphone_catalog_scope.dart';
import 'package:echo_mobile/features/headphone/headphone_correction_page.dart';
import 'package:echo_mobile/features/headphone/headphone_pick.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/playback_dsp_settings.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_headphone_catalog.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

HeadphonePick _pick(String id, {double gain = 6}) => HeadphonePick(
  brand: 'Sennheiser',
  product: 'HD $id',
  subtype: 'over-ear',
  preset: HeadphonePreset(
    source: HeadphoneCatalogSource.autoEq,
    id: 'autoeq:$id',
    model: 'Sennheiser HD $id',
    author: 'oratory1990',
    preampDb: -gain,
    filterCount: 1,
    configuration: jsonEncode({
      'preampDb': -gain,
      'bands': [
        {'type': 'peak_dip', 'frequencyHz': 1000, 'gainDb': gain, 'q': 1},
      ],
    }),
  ),
);

void main() {
  test('曲线按滤波器算出幅频响应', () {
    final response = correctionResponseOf(_pick('a').preset.configuration)!;
    final at1k = correctionFrequencies.indexWhere((f) => f >= 1000);
    expect(response[at1k], closeTo(6, .3));
    expect(response.first.abs(), lessThan(.1));
    expect(response.last.abs(), lessThan(.2));
    expect(correctionResponseOf('not json'), isNull);
    final shelf = correctionResponse(
      const CorrectionCurve(
        preampDb: 0,
        bands: [
          (type: 'low_shelf', frequency: 105, gain: 5, q: .7, slope: null),
        ],
      ),
    );
    expect(shelf.first, closeTo(5, .3));
    expect(shelf.last.abs(), lessThan(.1));
  });

  test('应用测量一次写入，最近使用去重并保留完整信息', () {
    final s = SettingsController(initial: {'usbExclusive': false});
    applyHeadphonePick(s, _pick('600'));
    applyHeadphonePick(s, _pick('650'));
    applyHeadphonePick(s, _pick('600'));
    expect(s.flag('headphoneOn'), isTrue);
    expect(s.text('headphone'), 'Sennheiser HD 600');
    expect(headphoneRecent(s).map((p) => p.product), ['HD 600', 'HD 650']);
    expect(currentHeadphonePick(s)!.preset.configuration, isNotEmpty);

    final restored = SettingsController(
      initial: {
        'headphoneRecent': s.text('headphoneRecent'),
        'headphonePresetId': s.text('headphonePresetId'),
        'headphoneConfiguration': s.text('headphoneConfiguration'),
      },
    );
    expect(currentHeadphonePick(restored)!.brand, 'Sennheiser');
  });

  test('按住对比只临时旁路耳机校正', () {
    final s = SettingsController(initial: {'usbExclusive': false});
    applyHeadphonePick(s, _pick('600'));
    expect(playbackDspOptions(s).headphoneProfile, isNotNull);
    s.headphoneAuditionBypass = true;
    expect(playbackDspOptions(s).headphoneProfile, isNull);
    expect(playbackDspOptions(s).headphoneConfiguration, isNull);
    s.headphoneAuditionBypass = false;
    expect(playbackDspOptions(s).headphoneConfiguration, isNotNull);
    expect(s.flag('headphoneOn'), isTrue);
  });

  test('默认完整校正，调节前级及各段增益，归零时只旁路耳机校正', () {
    final s = SettingsController(initial: {'usbExclusive': false});
    addTearDown(s.dispose);
    final pick = _pick('600');
    applyHeadphonePick(s, pick);
    expect(
      playbackDspOptions(s).headphoneConfiguration,
      pick.preset.configuration,
    );

    s.set('headphoneStrength', 50.0);
    final curve = CorrectionCurve.parse(
      playbackDspOptions(s).headphoneConfiguration!,
    )!;
    expect(curve.preampDb, -3);
    expect(curve.bands.single.gain, 3);
    expect(curve.bands.single.frequency, 1000);
    expect(curve.bands.single.q, 1);
    expect(s.text('headphoneConfiguration'), pick.preset.configuration);

    s.setAll({'headphoneStrength': 0.0, 'eqOn': true});
    expect(playbackDspOptions(s).headphoneProfile, isNull);
    expect(playbackDspOptions(s).headphoneConfiguration, isNull);
    expect(s.flag('eqOn'), isTrue);
    expect(s.flag('headphoneOn'), isTrue);
  });

  test('品牌按首字母分组，非字母归到 #', () {
    final index = BrandIndex([
      for (final n in ['AKG', 'Apple', 'Bose', '7Hz'])
        (id: n, name: n, productCount: 1),
    ]);
    expect(index.letters, ['A', 'B', '#']);
    expect(index.offsets['B'], greaterThan(index.offsets['A']!));
    expect(index.items.where((i) => i.letter != null), hasLength(3));
  });

  testWidgets('从品牌进入型号、比较测量并应用', (tester) async {
    final s = SettingsController(initial: {'usbExclusive': false});
    final player = PlayerController();
    addTearDown(s.dispose);
    addTearDown(player.dispose);
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      SettingsScope(
        settings: s,
        child: HeadphoneCatalogScope(
          catalog: SampleHeadphoneCatalog(),
          child: PlayerScope(
            player: player,
            child: MaterialApp(
              locale: const Locale('zh'),
              localizationsDelegates: appLocalizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: HeadphoneCorrectionPage()),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('还没选耳机'), findsOneWidget);
    expect(find.text('常用品牌'), findsOneWidget);

    // 打字即时过滤品牌。
    await tester.enterText(find.byType(TextField), 'senn');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('品牌'), findsOneWidget);
    await tester.tap(find.text('Sennheiser').first);
    await tester.pumpAndSettle();
    expect(find.text('HD 650'), findsOneWidget);

    await tester.tap(find.text('HD 650'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetFrame), findsOneWidget);
    // 校正还关着，按钮写明会一并开启。
    await tester.tap(find.text('应用并开启校正'));
    await tester.pumpAndSettle();

    expect(find.byType(SheetFrame), findsNothing);
    expect(s.flag('headphoneOn'), isTrue);
    expect(s.text('headphone'), 'Sennheiser HD 650');
    expect(currentHeadphonePick(s)?.product, 'HD 650');
    // 回到主页面，当前卡显示新型号。
    expect(find.text('HD 650'), findsWidgets);
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 100);
    await tester.tap(slider);
    await tester.pump();
    expect(s.number('headphoneStrength'), 50);
    expect(find.text('50%'), findsOneWidget);
    final graph = tester.widget<CorrectionGraph>(find.byType(CorrectionGraph));
    expect(
      graph.motion.shown,
      correctionResponseOf(effectiveHeadphoneConfiguration(s)!),
    );

    final labels = await AppLocalizations.delegate.load(const Locale('zh'));
    await tester.tap(find.text(labels.soundAudition));
    await tester.pumpAndSettle();
    expect(find.text(labels.hpAuditionCorrected), findsOneWidget);
    expect(find.text(labels.hpAuditionUncorrected), findsOneWidget);
  });
}
