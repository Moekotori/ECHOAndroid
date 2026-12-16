import 'dart:math' as math;

import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/features/equalizer/eq_controls.dart';
import 'package:echo_mobile/features/equalizer/equalizer_page.dart';
import 'package:echo_mobile/features/equalizer/peq_filter_editor.dart';
import 'package:echo_mobile/features/equalizer/peq_graph.dart';
import 'package:echo_mobile/features/settings/equalizer_presets.dart';
import 'package:echo_mobile/features/settings/parametric_equalizer.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/generated/app_localizations.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 先推一帧让转场开始，再等它跑完。
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  test('预设切换记入最近，手动曲线暂存后可找回', () {
    final s = SettingsController(initial: {'usbExclusive': false});
    applyEqPreset(s, 'harmanIe2019');
    expect(eqGains(s), eqPresets['harmanIe2019']);
    expect(s.text('eqBase'), 'harmanIe2019');

    setEqBand(s, 5, 3);
    expect(s.text('eqPreset'), eqCustom);
    applyEqPreset(s, '人声');
    expect(eqRecent(s).take(2), ['人声', 'harmanIe2019']);
    applyEqPreset(s, eqCustom);
    expect(eqGains(s)[5], 3);

    // 拖回和某个预设完全一致时，自动认回该预设。
    applyEqPreset(s, '平直');
    setEqBand(s, 0, 6);
    for (final (i, g) in eqPresets['低音增强']!.indexed) {
      setEqBand(s, i, g);
    }
    expect(s.text('eqPreset'), '低音增强');
  });

  test('用户预设保存、同名覆盖与删除', () {
    final s = SettingsController();
    setEqBand(s, 2, 4);
    saveEqUserPreset(s, ' 我的耳机 ');
    expect(s.text('eqPreset'), 'user:我的耳机');
    expect(
      equalizerPresetLabel(
        lookupAppLocalizations(const Locale('zh')),
        'user:我的耳机',
      ),
      '我的耳机',
    );
    setEqBand(s, 3, -2);
    saveEqUserPreset(s, '我的耳机');
    expect(eqUserPresets(s), hasLength(1));
    expect(eqUserPresets(s).single.gains[3], -2);

    deleteEqUserPreset(s, 'user:我的耳机');
    expect(eqUserPresets(s), isEmpty);
    expect(s.text('eqPreset'), eqCustom);
    expect(eqGains(s)[3], -2);
  });

  test('建议前级按最高提升取整', () {
    expect(eqSuggestedPreamp([0, 5.2, 0, 0, 0, 0, 0, 0, 0, 0]), -5.5);
    expect(eqSuggestedPreamp(List.filled(10, -3)), 0);
  });

  testWidgets('按住对比时临时旁路，松手或离开页面后恢复', (tester) async {
    final s = SettingsController(
      initial: {'eqOn': true, 'usbExclusive': false, 'eqPreset': '摇滚'},
    );
    applyEqPreset(s, '摇滚');
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      SettingsScope(
        settings: s,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: EqualizerPage()),
        ),
      ),
    );
    await settle(tester);

    final hold = await tester.startGesture(tester.getCenter(find.text('按住对比')));
    await tester.pump();
    expect(s.eqAuditionBypass, isTrue);
    expect(find.text('正在听原声'), findsOneWidget);
    await hold.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.eqAuditionBypass, isFalse);

    // 前级一键设到建议值：按实际叠加的频响（5.8 dB），不是最高一段的 5 dB。
    await tester.tap(find.text('一键设置'));
    await settle(tester);
    expect(s.number('eqPreamp'), -6);
    expect(find.byType(EqPreampRow), findsOneWidget);

    // 预设库：切换分类后点选目标曲线。
    await tester.tap(find.text('全部预设'));
    await settle(tester);
    // 搜索跨全部分类，分类标签收起。
    await tester.enterText(find.byType(TextField), 'harman');
    await settle(tester);
    expect(find.text('Harman 头戴 2018'), findsOneWidget);
    expect(find.text('人声'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await settle(tester);
    // 左右滑动翻到下一个分类。
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await settle(tester);
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    await tester.tap(find.text('目标曲线').first);
    await settle(tester);
    await tester.tap(find.text('Harman 入耳 2019'));
    await settle(tester);
    expect(s.text('eqPreset'), 'harmanIe2019');
    expect(find.byType(SheetFrame), findsNothing);

    await tester.tap(find.text('完成'));
    await settle(tester);
    final held = await tester.startGesture(tester.getCenter(find.text('按住对比')));
    await tester.pump();
    expect(s.eqAuditionBypass, isTrue);
    await tester.pumpWidget(const SizedBox());
    await held.up();
    expect(s.eqAuditionBypass, isFalse);
  });

  test('参数滤波器文本往返，图示曲线换成等效滤波器', () {
    const text = 'PK 1000 -3 1\nLS 105 4.5 0.71\nHS 9000 2 0.7';
    expect(formatParametricEqualizer(parseParametricEqualizer(text)!), text);
    expect(parseParametricEqualizer('PK 10 3 1'), isNull);
    expect(parseParametricEqualizer('BP 1000 3 1'), isNull);

    // 单段峰值滤波器的峰就是它自己的增益。
    final single = graphicAsParametric([0, 5.2, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(single, hasLength(1));
    expect(peqPeakBoost(single), closeTo(5.2, .02));
    // 相邻频段一起提升时叠加得更高。
    expect(eqResponsePeak(eqPresets['低音增强']!), greaterThan(7));
    expect(peqPeakBoost(const []), 0);
    expect(formatHz(56.4), '56 Hz');
    expect(formatHz(1230), '1.23 kHz');
    expect(formatHz(12500), '12.5 kHz');
  });

  test('第一次切到参数模式沿用当前曲线，之后两边各自保留', () {
    final s = SettingsController(initial: {'usbExclusive': false});
    applyEqPreset(s, '低音增强');
    setEqParametric(s, true);
    expect(s.flag('peqEnabled'), isTrue);
    final seeded = parametricEqualizerBands(s);
    expect(seeded.map((b) => b.frequencyHz), [31, 62, 125, 250]);
    expect(seeded.first.gainDb, 6);

    setPeqBands(s, [seeded.first]);
    setEqParametric(s, false);
    expect(parametricEqualizerBands(s), isEmpty);
    expect(eqGains(s), eqPresets['低音增强']);
    setEqParametric(s, true);
    expect(parametricEqualizerBands(s), [seeded.first]);
  });

  testWidgets('参数模式：轻点加滤波器，拖动圆点，改类型后删除', (tester) async {
    final s = SettingsController(
      initial: {'eqOn': true, 'usbExclusive': false, 'haptics': false},
    );
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      SettingsScope(
        settings: s,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: EqualizerPage()),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('参数均衡'));
    await settle(tester);
    expect(s.flag('peqEnabled'), isTrue);
    expect(find.text('没有滤波器'), findsOneWidget);
    expect(find.text('轻点图表添加滤波器'), findsOneWidget);

    // 在图的中上部轻点：约 1 kHz、正增益的峰值滤波器。
    final graph = tester.getRect(find.byType(PeqGraph));
    await tester.tapAt(Offset(graph.center.dx, graph.top + 70));
    await settle(tester);
    var bands = parametricEqualizerBands(s);
    expect(bands, hasLength(1));
    expect(bands.single.type, 'PK');
    expect(bands.single.gainDb, greaterThan(3));
    expect(find.byType(PeqFilterEditor), findsOneWidget);
    expect(find.text('1 个滤波器'), findsOneWidget);

    // 按住圆点往右下拖：频率升高、增益降低。
    final before = bands.single;
    final x =
        graph.left +
        22 +
        (graph.width - 44) *
            (math.log(before.frequencyHz / 20) / math.log(1000));
    final y =
        graph.top + 16 + (1 - (before.gainDb + 12) / 24) * (280 - 16 - 34);
    final drag = await tester.startGesture(Offset(x, y));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(10, 10));
      await tester.pump();
    }
    await drag.up();
    await settle(tester);
    final after = parametricEqualizerBands(s).single;
    expect(after.frequencyHz, greaterThan(before.frequencyHz));
    expect(after.gainDb, lessThan(before.gainDb));

    await tester.tap(find.text('高架'));
    await settle(tester);
    expect(parametricEqualizerBands(s).single.type, 'HS');

    await tester.tap(find.text('移除'));
    await settle(tester);
    expect(parametricEqualizerBands(s), isEmpty);
    expect(find.byType(PeqFilterEditor), findsNothing);

    // 切回图示，原曲线还在。
    await tester.tap(find.text('图示均衡'));
    await settle(tester);
    expect(s.flag('peqEnabled'), isFalse);
  });
}
