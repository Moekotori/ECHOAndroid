import 'dart:ui' as ui;

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/glass.dart';
import 'package:echo_mobile/design/page_surface.dart';
import 'package:echo_mobile/features/backdrop/app_background.dart';
import 'package:echo_mobile/features/backdrop/background_crop_page.dart';
import 'package:echo_mobile/features/backdrop/background_files.dart';
import 'package:echo_mobile/features/backdrop/background_looks.dart';
import 'package:echo_mobile/features/backdrop/background_render.dart';
import 'package:echo_mobile/features/backdrop/background_tune.dart';
import 'package:echo_mobile/features/settings/settings_catalog.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/generated/app_localizations.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_background.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const phone = 9 / 19.5;

  test('cover crop centers the screen ratio inside the image', () {
    final wide = coverCrop(const Size(3000, 2000), phone);
    expect(wide.top, 0);
    expect(wide.height, 1);
    expect(wide.center.dx, closeTo(.5, 1e-9));
    expect(wide.width * 3000 / 2000, closeTo(phone, 1e-9));

    final tall = coverCrop(const Size(1000, 4000), phone);
    expect(tall.left, 0);
    expect(tall.width, 1);
    expect(1000 / (tall.height * 4000), closeTo(phone, 1e-9));
  });

  test('fitting a saved crop keeps its center, ratio and bounds', () {
    const image = Size(2400, 1600);
    final fitted = fitCrop(const Rect.fromLTWH(.6, .1, .3, .5), image, phone);
    expect(
      fitted.width * image.width / (fitted.height * image.height),
      closeTo(phone, 1e-9),
    );
    expect(fitted.left, greaterThanOrEqualTo(0));
    expect(fitted.right, lessThanOrEqualTo(1 + 1e-9));
    expect(fitted.center.dx, closeTo(.75, 1e-9));

    final broken = normalizeCrop(
      const Rect.fromLTWH(0, 0, double.nan, 1),
      image,
      phone,
    );
    expect(broken, coverCrop(image, phone));
  });

  test('tone matrix is identity at neutral settings', () {
    final m = toneMatrix(1, 1);
    expect(m.sublist(0, 3), [
      closeTo(1, 1e-9),
      closeTo(0, 1e-9),
      closeTo(0, 1e-9),
    ]);
    final gray = toneMatrix(1, 0);
    expect(gray[0], closeTo(gray[5 + 0], 1e-9));
  });

  testWidgets('background renders, follows tab scope and clears', (
    tester,
  ) async {
    final settings = SettingsController();
    final files = MemoryBackgroundFiles();
    final background = AppBackground(settings: settings, files: files);
    addTearDown(background.dispose);

    await tester.runAsync(() async {
      final bytes = (await pickSampleBackground())!;
      final image = await decodeBackground(bytes);
      await background.adopt(
        bytes,
        image,
        coverCrop(Size(image.width.toDouble(), image.height.toDouble()), phone),
      );
      for (var i = 0; i < 50 && background.preview == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(background.hasImage, isTrue);
    expect(background.preview, isNotNull);
    expect(background.forTab(0), isNotNull);
    expect(background.preview!.accents, hasLength(2));
    expect(background.preview!.cardTint, .5);

    settings.set('bgLibrary', false);
    expect(background.forTab(1), isNull);
    expect(background.forTab(3), isNotNull);

    settings.set('bgVeil', .2);
    expect(background.preview!.veil, .2);

    await tester.runAsync(() async {
      await background.remove();
      for (var i = 0; i < 50 && background.preview != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(background.preview, isNull);
    expect(background.forTab(0), isNull);

    // 移除后文件还在，撤销能原样找回；撤销期结束才删。
    expect(background.canUndoRemove, isTrue);
    final name = settings.text('bgImage');
    expect(name, isEmpty);
    await tester.runAsync(() async {
      background.undoRemove();
      for (var i = 0; i < 50 && background.preview == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(background.hasImage, isTrue);
    expect(background.preview, isNotNull);
    expect(background.canUndoRemove, isFalse);

    final kept = settings.text('bgImage');
    await tester.runAsync(() async {
      await background.remove();
      await background.commitRemove();
    });
    expect(background.canUndoRemove, isFalse);
    expect(await files.read(kept), isNull);
  });

  testWidgets('overlay keeps text readable on contrasting images', (
    tester,
  ) async {
    late ui.Image image;
    await tester.runAsync(() async {
      image = await decodeBackground((await pickSampleBackground())!);
    });
    PageBackdropData data(double luma, double veil) =>
        PageBackdropData(image: image, veil: veil, luma: luma);
    // Dark theme, bright image: an automatic floor before the user's amount.
    final bright = data(.8, 0).veilFor(EchoColors.dark);
    expect(bright, greaterThan(.55));
    expect(data(.8, .5).veilFor(EchoColors.dark), greaterThan(bright));
    // Dark theme, dark image: only what the user chose.
    expect(data(.15, .25).veilFor(EchoColors.dark), closeTo(.25, 1e-9));
    // Light theme mirrors it.
    expect(data(.15, 0).veilFor(EchoColors.light), greaterThan(.55));
    expect(data(.9, .25).veilFor(EchoColors.light), closeTo(.25, 1e-9));
    image.dispose();
  });

  testWidgets('page surface paints once per route', (tester) async {
    late ui.Image image;
    await tester.runAsync(() async {
      image = await decodeBackground((await pickSampleBackground())!);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PageBackdrop(
          data: PageBackdropData(image: image, veil: .4, luma: .5),
          child: const PageSurface(
            child: PageSurface(child: Scaffold(body: Text('page'))),
          ),
        ),
      ),
    );
    expect(find.byType(RawImage), findsOneWidget);
    final scaffold = tester.element(find.byType(Scaffold));
    expect(Theme.of(scaffold).scaffoldBackgroundColor.a, 0);
    image.dispose();
  });

  testWidgets('page keeps its scroll position when the backdrop toggles', (
    tester,
  ) async {
    late ui.Image image;
    await tester.runAsync(() async {
      image = await decodeBackground((await pickSampleBackground())!);
    });
    final data = PageBackdropData(image: image, veil: .4, luma: .5);
    Widget page(PageBackdropData? backdrop) => MaterialApp(
      home: PageBackdrop(
        data: backdrop,
        child: PageSurface(
          child: Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < 60; i++)
                  SizedBox(height: 60, child: Text('row $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page(data));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    double offset() =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    final before = offset();
    expect(before, greaterThan(500));
    await tester.pumpWidget(page(null));
    expect(offset(), before);
    await tester.pumpWidget(page(data));
    expect(offset(), before);
    image.dispose();
  });

  testWidgets('cards pick up a wallpaper gradient inside the backdrop', (
    tester,
  ) async {
    late ui.Image image;
    await tester.runAsync(() async {
      image = await decodeBackground((await pickSampleBackground())!);
    });
    Widget page(double tint) => MaterialApp(
      home: PageBackdrop(
        data: PageBackdropData(
          image: image,
          veil: .3,
          luma: .5,
          accents: const [Color(0xFF3366CC), Color(0xFFCC6633)],
          cardTint: tint,
        ),
        child: const Center(
          child: GlassCard(radius: 20, child: SizedBox(width: 80, height: 40)),
        ),
      ),
    );
    Finder gradient() => find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).gradient != null,
    );
    await tester.pumpWidget(page(.5));
    expect(gradient(), findsOneWidget);
    await tester.pumpWidget(page(0));
    expect(gradient(), findsNothing);
    image.dispose();
  });

  testWidgets('tune slider shows its value while dragging', (tester) async {
    final settings = SettingsController();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: const Scaffold(body: Center(child: BackgroundTunePanel())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bubble = find.byWidgetPredicate(
      (w) => w is AnimatedOpacity && w.child is AnimatedSlide,
    );
    double shown() => tester.widget<AnimatedOpacity>(bubble).opacity;
    expect(shown(), 0);

    final track = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.slider == true,
    );
    final start = tester.getTopLeft(track) + Offset(12, tester.getSize(track).height / 2);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(shown(), 1);
    expect(settings.number('bgBlur'), greaterThan(0));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(shown(), 0);
  });

  test('styles land on slider steps and reset clears them', () {
    // 与设置页滑块一致：模糊 0–1/20，亮度 .3–1.3/20，饱和度 0–2/20。
    bool onStep(double v, double min, double max, int divisions) {
      final steps = (v - min) / (max - min) * divisions;
      return (steps - steps.round()).abs() < 1e-6;
    }

    for (final look in backgroundLooks) {
      expect(onStep(look.blur, 0, 1, 20), isTrue);
      expect(onStep(look.brightness, .3, 1.3, 20), isTrue);
      expect(onStep(look.saturation, 0, 2, 20), isTrue);
    }
    final settings = SettingsController();
    expect(backgroundToneChanged(settings), isFalse);
    final dim = backgroundLooks[3];
    settings.setAll({
      'bgBlur': dim.blur,
      'bgBrightness': dim.brightness,
      'bgSaturation': dim.saturation,
    });
    expect(backgroundToneChanged(settings), isTrue);
    settings.setAll(backgroundToneDefaults);
    expect(backgroundToneChanged(settings), isFalse);
  });

  test('settings search reaches the background controls', () {
    final index = SettingsSearchIndex(
      lookupAppLocalizations(const Locale('zh')),
    );
    for (final word in ['遮罩', '模糊', '磨砂', '卡片渐变']) {
      expect(
        index.search(word).map((h) => h.page.id),
        contains('background'),
        reason: word,
      );
    }
  });
}
