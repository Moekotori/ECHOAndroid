import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/library/library_overview_source.dart';
import 'package:echo_mobile/features/onboarding/onboarding_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/preview/sample_library_overview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('first-run flag', () {
    test('a fresh install starts with the introduction', () async {
      final settings = await SettingsController.load(MemorySettingsStore());
      addTearDown(settings.dispose);
      expect(settings.flag('onboarded'), isFalse);
    });

    test('an upgraded install with saved settings skips it', () async {
      final settings = await SettingsController.load(
        MemorySettingsStore({'theme': '深色'}),
      );
      addTearDown(settings.dispose);
      expect(settings.flag('onboarded'), isTrue);
    });

    test('finishing is saved', () async {
      final store = MemorySettingsStore();
      final settings = await SettingsController.load(store);
      settings.set('onboarded', true);
      await settings.flush();
      settings.dispose();
      final reopened = await SettingsController.load(store);
      addTearDown(reopened.dispose);
      expect(reopened.flag('onboarded'), isTrue);
    });
  });

  /// 引导里有循环的小动画，不能等 pumpAndSettle；按帧走够一段时间。
  Future<void> settle(WidgetTester t, [int ms = 1600]) async {
    for (var i = 0; i < ms ~/ 16; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<List<bool>> show(WidgetTester t, {required bool library}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final settings = SettingsController();
    addTearDown(settings.dispose);
    final done = <bool>[];
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: echoTheme(Brightness.light),
        home: SettingsScope(
          settings: settings,
          child: LibraryOverviewScope(
            source: library ? SampleLibraryOverview(SampleLibrary()) : null,
            child: OnboardingPage(onDone: done.add),
          ),
        ),
      ),
    );
    await settle(t);
    return done;
  }

  testWidgets('walks from welcome through folders to connecting', (t) async {
    final done = await show(t, library: true);
    expect(find.text('Every song, as it should sound'), findsOneWidget);

    await t.tap(find.text('Next'));
    await settle(t, 800);
    expect(find.text('Add your music'), findsOneWidget);
    expect(find.text('Add folder'), findsOneWidget);

    await t.tap(find.text('Next'));
    await settle(t, 800);
    expect(find.text('Connect your computer'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);

    await t.tap(find.text('Connect'));
    await t.pump();
    expect(done, isEmpty, reason: 'the echo reveal plays first');
    await settle(t, 900);
    expect(done, [true]);
  });

  testWidgets('pages follow a swipe', (t) async {
    await show(t, library: false);
    await t.drag(find.text('Every song, as it should sound'), const Offset(-300, 0));
    await settle(t, 800);
    expect(find.text('Connect your computer'), findsOneWidget);
    await t.drag(find.text('Connect your computer'), const Offset(300, 0));
    await settle(t, 800);
    expect(find.text('Every song, as it should sound'), findsOneWidget);
  });

  testWidgets('skip finishes right away', (t) async {
    final done = await show(t, library: true);
    await t.tap(find.text('Skip'));
    await settle(t, 900);
    expect(done, [false]);
  });

  testWidgets('without a phone library the folder step is left out', (t) async {
    final done = await show(t, library: false);
    await t.tap(find.text('Next'));
    await settle(t, 800);
    expect(find.text('Connect your computer'), findsOneWidget);
    await t.tap(find.text('Get started'));
    await settle(t, 900);
    expect(done, [false]);
  });

  testWidgets('settings can show the guide again', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(t.platformDispatcher.clearLocalesTestValue);
    await t.pumpWidget(const EchoApp(preview: true));
    await settle(t, 2000);
    expect(find.text('原样播放每一首'), findsNothing);

    await t.tap(find.bySemanticsLabel('设置'));
    await settle(t, 800);
    await t.ensureVisible(find.text('关于'));
    await settle(t, 400);
    await t.tap(find.text('关于'));
    await settle(t, 800);
    await t.ensureVisible(find.text('再看一遍引导'));
    await settle(t, 400);
    await t.tap(find.text('再看一遍引导'));
    await settle(t);
    expect(find.text('原样播放每一首'), findsOneWidget);

    await t.tap(find.text('跳过'));
    await settle(t, 900);
    expect(find.text('原样播放每一首'), findsNothing);
    expect(find.text('再看一遍引导'), findsOneWidget);
  });
}
