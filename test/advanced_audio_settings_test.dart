import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/mseb_ruler.dart';
import 'package:echo_mobile/features/settings/playback_dsp_binding.dart';
import 'package:echo_mobile/features/settings/settings_catalog.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_detail_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('MSEB、声道路由和响度设置按原生契约下发', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    final settings = SettingsController(initial: {'usbExclusive': false});
    final player = PlayerController();
    final binding = PlaybackDspBinding(settings, LocalPlayback.device!);
    addTearDown(settings.dispose);
    addTearDown(player.dispose);
    addTearDown(binding.dispose);
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));

    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: SettingsDetailPage(
                  page: settingPage(context.l10n, 'mseb'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('预设'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('温暖'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments['mseb'], isNull);
    await tester.tap(find.text('启用 MSEB'));
    await tester.pumpAndSettle();

    settings.setAll({
      'channelMode': 'sum',
      'channelSwap': true,
      'channelSidesOn': true,
      'channel.left.delay': 2.0,
      'channel.right.invert': true,
      'channel.right.high': 1.5,
      'replayGain': '自动',
      'replayGainPreamp': -2.0,
      'pcmVolume': -24.0,
      'equalLoudnessOn': true,
    });
    await tester.pump(const Duration(milliseconds: 80));
    final arguments = calls.last.arguments as Map<Object?, Object?>;
    expect(arguments['mseb'], [30, 20, 15, 25, 10, -10, -20, -25, -15, 0]);
    expect(arguments['channelRouting'], {
      'enabled': true,
      'mode': 'sum',
      'swap': true,
      'constantPower': true,
      'left': {
        'gainDb': 0,
        'invert': false,
        'delayMs': 2,
        'toneDb': [0, 0, 0],
      },
      'right': {
        'gainDb': 0,
        'invert': true,
        'delayMs': 0,
        'toneDb': [0, 0, 1.5],
      },
    });
    expect(arguments['replayGain'], 'auto');
    expect(arguments['loudness'], {
      'volumeDb': -24,
      'replayGainPreampDb': -2,
      'compensation': {'referenceDb': -10, 'bassDb': 6, 'trebleDb': 3},
    });

    final sent = calls.length;
    settings.set('theme', '深色');
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.length, sent);
    settings.set('channelRoutingOn', false);
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.last.arguments['channelRouting']['enabled'], isFalse);
    expect(settings.text('channelMode'), 'sum');
  });

  testWidgets('MSEB 刻度条拖动、双击归零，预设弹层应用和保存', (tester) async {
    final settings = SettingsController(initial: {'usbExclusive': false});
    final player = PlayerController();
    addTearDown(settings.dispose);
    addTearDown(player.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: SettingsDetailPage(
                  page: settingPage(context.l10n, 'mseb'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('中性'), findsOneWidget);
    expect(find.text('冷亮'), findsOneWidget);

    final scale = find.descendant(
      of: find.byType(MsebRuler).first,
      matching: find.byType(CustomPaint),
    );
    await tester.drag(scale, const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(settings.number('mseb.temperature'), greaterThan(0));
    expect(find.text('自定义'), findsOneWidget);

    final at = tester.getCenter(scale) + const Offset(-60, 0);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    expect(settings.number('mseb.temperature'), lessThan(0));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(settings.number('mseb.temperature'), 0);

    await tester.tap(find.text('预设'));
    await tester.pumpAndSettle();
    expect(find.text('暂无 MSEB 个人预设。'), findsOneWidget);
    await tester.tap(find.text('低音'));
    await tester.pumpAndSettle();
    expect(
      [
        for (final b in PlaybackMsebBand.values)
          settings.number('mseb.${b.name}'),
      ],
      [10, 50, 35, 15, 0, 0, -10, -10, 10, 10],
    );
    expect(find.text('低音'), findsOneWidget);

    await tester.tap(find.text('预设'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('保存当前参数'));
    await tester.pumpAndSettle();
    expect(find.text('我的预设'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '夜间');
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();
    expect(find.text('夜间'), findsOneWidget);
    expect(settings.text('msebUserPresets'), contains('夜间'));
  });
}
