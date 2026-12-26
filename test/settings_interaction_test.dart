import 'dart:convert';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/equalizer/eq_files_sheet.dart';
import 'package:echo_mobile/features/equalizer/eq_motion.dart';
import 'package:echo_mobile/features/equalizer/eq_preset_sheet.dart';
import 'package:echo_mobile/features/equalizer/peq_text_sheet.dart';
import 'package:echo_mobile/features/settings/equalizer_presets.dart';
import 'package:echo_mobile/features/settings/mseb_presets.dart';
import 'package:echo_mobile/features/settings/parametric_equalizer.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/theme_gallery_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late SettingsController settings;
  setUp(() {
    settings = SettingsController(initial: {'haptics': false});
    addTearDown(settings.dispose);
  });

  Future<void> mount(
    WidgetTester t, {
    Widget? page,
    void Function(BuildContext)? open,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(
      SettingsScope(
        settings: settings,
        child: MaterialApp(
          theme: echoTheme(Brightness.light),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body:
                page ??
                Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () => open!(context),
                      child: const Text('打开'),
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
    if (open != null) await t.tap(find.text('打开'));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label).hitTestable().last);
    await t.pumpAndSettle();
  }

  Future<void> rotate(WidgetTester t) async {
    t.view.physicalSize = const Size(844, 390);
    t.view.viewInsets = const FakeViewPadding(bottom: 198);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  final field = find.byType(TextField);
  TextEditingController input(WidgetTester t) =>
      t.widget<TextField>(field).controller!;

  testWidgets('连续保存均衡曲线不覆盖，手动同名取消后保留输入', (t) async {
    saveEqUserPreset(settings, '我的预设');
    setEqBand(settings, 0, 4);
    await mount(t, open: showEqSavePreset);
    expect(input(t).text, '我的预设 2');
    await tap(t, '保存');
    expect(eqUserPresets(settings).map((e) => e.gains.first), [4, 0]);
    setEqBand(settings, 0, 6);
    await tap(t, '打开');
    await t.enterText(field, '  我的预设  ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('覆盖已有预设？'), findsOneWidget);
    await tap(t, '取消');
    expect(input(t).text.trim(), '我的预设');
    expect(eqUserPresets(settings).map((e) => e.gains.first), [4, 0]);
    await tap(t, '保存');
    await tap(t, '覆盖保存');
    expect(eqUserPresets(settings).map((e) => e.gains.first), [6, 4]);
  });

  testWidgets('预设库管理入口先展开删除操作，换选预设一次生效，横屏保留搜索', (t) async {
    final motion = EqCurveMotion(t);
    addTearDown(motion.dispose);
    saveEqUserPreset(settings, '人声加强');
    await mount(
      t,
      open: (context) => showEqPresetLibrary(context, motion: motion),
    );
    await t.enterText(field, '人声');
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.more_horiz_rounded));
    await t.pumpAndSettle();
    expect(find.text('删除'), findsOneWidget);
    expect(eqUserPresets(settings), hasLength(1));
    await tap(t, '人声');
    expect(settings.text('eqPreset'), '人声');
    expect(eqUserPresets(settings), hasLength(1));
    await t.enterText(field, '不存在');
    await t.pumpAndSettle();
    await tap(t, '清除搜索');
    expect(input(t).text, isEmpty);
    await t.enterText(field, '人声');
    await t.pump();
    await t.enterText(field, '');
    await t.pump();
    await t.enterText(field, '人声');
    await rotate(t);
    expect(input(t).text, '人声');
    expect(
      t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    expect(find.text('人声').hitTestable(), findsWidgets);
    await tap(t, '完成');
    expect(field, findsNothing);
  });

  testWidgets('MSEB 重名不区分大小写，空白或冲突时在原处修正', (t) async {
    settings.set(
      'msebUserPresets',
      jsonEncode([
        for (final name in ['晨间', 'NIGHT'])
          {'name': name, 'values': List.filled(10, 0)},
      ]),
    );
    await mount(t, open: (context) => renameMsebPreset(context, '晨间'));
    for (final invalid in ['  ', ' night ']) {
      await t.enterText(field, invalid);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(input(t).text, invalid);
    }
    expect(find.text('此预设名称已存在。'), findsOneWidget);
    expect(msebPersonalPresets(settings).first.name, '晨间');
    await t.enterText(field, '午后');
    await t.pumpAndSettle();
    await tap(t, '保存');
    expect(msebPersonalPresets(settings).map((p) => p.name), ['午后', 'NIGHT']);
  });

  test('参数文本报错位置按原文计算，含空行、缩进和 CRLF', () {
    for (final (line, expected, token) in [
      ('XX 900 2 1', PeqInputProblem.type, 'XX'),
      ('HS 9 2 1', PeqInputProblem.frequency, '9'),
      ('LS 900 NaN 1', PeqInputProblem.gain, 'NaN'),
      ('PK 700 1 0', PeqInputProblem.quality, '0'),
    ]) {
      final raw = 'LS 220 1 1\r\n\r\n   $line   ';
      (PeqInputProblem, int, String)? error;
      expect(
        parseParametricEqualizer(
          raw,
          onInvalid: (problem, n, start, end) {
            error = (problem, n, raw.substring(start, end));
          },
        ),
        isNull,
      );
      expect(error, (expected, 3, token));
    }
  });

  testWidgets('横屏粘贴前不读剪贴板，选中错误字段，修正并保存才应用', (t) async {
    const previous = 'LS 200 -2 1';
    settings.set('peqBands', previous);
    var reads = 0;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      reads++;
      return {'text': 'PK 800 1 1\n\nHS 9200 17 0.7'};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await mount(t, open: (context) => showPeqTextSheet(context, settings));
    await rotate(t);
    expect(reads, 0);
    await t.tap(find.byIcon(Icons.content_paste_rounded));
    await t.pumpAndSettle();
    expect(reads, 1);
    await tap(t, '保存');
    final controller = input(t);
    expect(controller.selection.textInside(controller.text), '17');
    expect(find.textContaining('第 3 行').hitTestable(), findsOneWidget);
    expect(settings.text('peqBands'), previous);
    await t.enterText(field, controller.text.replaceFirst('17', '7'));
    await t.pumpAndSettle();
    expect(find.textContaining('第 3 行'), findsNothing);
    await tap(t, '保存');
    expect(settings.text('peqBands'), 'PK 800 1 1\nHS 9200 7 0.7');
  });

  testWidgets('长文本滚回出错行，错误提示和保存按钮始终可见', (t) async {
    await mount(t, open: (context) => showPeqTextSheet(context, settings));
    t.view.physicalSize = const Size(360, 680);
    t.view.viewInsets = const FakeViewPadding(bottom: 332);
    final lines = List.filled(24, 'PK 300 1 0.7');
    lines[1] = 'HS 9200 17 1';
    await t.enterText(field, lines.join('\n'));
    await t.pumpAndSettle();
    await tap(t, '保存');
    final controller = input(t);
    final editor = t.state<EditableTextState>(find.byType(EditableText));
    final render = editor.renderEditable;
    final position = render.getLocalRectForCaret(controller.selection.extent);
    final y = render.localToGlobal(position.center).dy;
    final error = find.textContaining('第 2 行').hitTestable();
    expect(error, findsOneWidget);
    expect(y, inInclusiveRange(0, t.getTopLeft(error).dy));
    expect(controller.selection.textInside(controller.text), '17');
    expect(find.text('保存').hitTestable(), findsOneWidget);
  });

  const channel = MethodChannel('app.echo.platform/library');
  testWidgets('导入仅有同名时询问，取消及全部跳过都保留原来的预设', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final policies = <String>[];
    var incoming = 'Room';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickEqPresets') {
        return [
          {'id': 'demo', 'name': incoming, 'code': 'ECHOEQ1.test'},
        ];
      }
      if (call.method == 'mergeEqPresets') {
        policies.add(call.arguments['policy'] as String);
        return call.arguments['incoming'];
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await mount(t, open: showEqFiles);
    await tap(t, '导入预设');
    expect(policies, ['Add']);
    expect(find.text('Room'), findsOneWidget);
    final before = settings.text('eqPortablePresets');
    incoming = 'room';
    await tap(t, '导入预设');
    expect(find.text('有 1 项重名'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(settings.text('eqPortablePresets'), before);
    await tap(t, '导入预设');
    await tap(t, '跳过同名预设');
    expect(policies, ['Add']);
    expect(settings.text('eqPortablePresets'), before);
    await tap(t, '导入预设');
    await tap(t, '覆盖同名预设');
    expect(policies, ['Add', 'Replace']);
    expect(find.text('room'), findsOneWidget);
  });

  testWidgets('预设包批量选择、清空和 PC 格式导出按实际勾选提交', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final exports = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'exportEqPresets');
      exports.add(call.arguments as Map);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final name in ['耳机', '书房', '通勤']) {
      saveEqUserPreset(settings, name);
    }
    await mount(t, open: showEqFiles);
    await tap(t, '导出预设');
    expect(find.text('已选 1 项'), findsOneWidget);
    await tap(t, '全选');
    expect(find.text('已选 4 项'), findsOneWidget);
    await tap(t, '取消全选');
    expect(find.text('已选 0 项'), findsOneWidget);
    await tap(t, '通勤');
    await tap(t, 'PC JSON');
    expect(exports, isEmpty);
    t.view.physicalSize = const Size(844, 390);
    await t.pumpAndSettle();
    await tap(t, '导出预设');
    expect(exports.single['pcJson'], true);
    expect((exports.single['presets'] as List).single['name'], '通勤');
  });

  testWidgets('超过 64 项时，保留手工勾选且不会超量导出', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final exported = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final rows = call.arguments['presets'] as List;
      exported.addAll(rows.map((row) => row['name'] as String));
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    settings.set(
      'eqUserPresets',
      jsonEncode([
        for (var i = 0; i < 66; i++)
          {'name': '音效$i', 'gains': List.filled(eqBands.length, 0)},
      ]),
    );
    await mount(t, open: showEqFiles);
    await tap(t, '导出预设');
    await t.scrollUntilVisible(
      find.text('音效65'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
    await tap(t, '音效65');
    await tap(t, '选满 64 项');
    expect(find.text('已选 64 项'), findsOneWidget);
    await tap(t, '导出预设');
    expect(exported, hasLength(64));
    expect(exported, contains('音效65'));
    expect(exported, contains('当前曲线'));
  });

  testWidgets('主题可按风格、名称和 ID 找到，点选生效，清空恢复列表', (t) async {
    settings.set('themePreset', 'matchaCream');
    await mount(t, page: const ThemeGalleryPage());
    expect(find.text('抹茶奶油').hitTestable(), findsOneWidget);
    await t.enterText(field, '柔和');
    await t.pumpAndSettle();
    expect(find.text('渐变'), findsNothing);
    expect(find.text('樱粉奶霜'), findsOneWidget);
    await t.enterText(field, 'PEACH soda');
    await t.pumpAndSettle();
    await tap(t, '蜜桃苏打');
    expect(settings.text('themePreset'), 'peachSoda');
    await t.enterText(field, '抹茶');
    await t.pumpAndSettle();
    await tap(t, '抹茶奶油');
    expect(settings.text('themePreset'), 'matchaCream');
    await t.enterText(field, '不存在');
    await t.pumpAndSettle();
    await tap(t, '清除搜索');
    expect(input(t).text, isEmpty);
    await tap(t, '恢复默认');
    expect(settings.text('themePreset'), isEmpty);
  });
}
