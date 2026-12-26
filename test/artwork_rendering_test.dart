import 'dart:async';
import 'dart:ui' as ui;

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/eq_bars.dart';
import 'package:echo_mobile/design/motion.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/features/lyrics/backdrops/artwork_print.dart';
import 'package:echo_mobile/features/lyrics/backdrops/aurora_backdrop.dart';
import 'package:echo_mobile/features/lyrics/backdrops/cover_palette.dart';
import 'package:echo_mobile/features/lyrics/lyrics_backdrop.dart';
import 'package:echo_mobile/features/lyrics/styles/legacy_lyrics_look.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/play_pause_ring.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/spinning_disc.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('无变更的自动扫描后重试缺图，保留已显示的封面', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('app.echo.platform/library');
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      reads++;
      return reads == 1 ? null : Uint8List.fromList([reads]);
    });
    const missing = CoverArt(1, localTrackId: 'scan-miss');
    const loaded = CoverArt(2, localTrackId: 'scan-hit');
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      CoverImage.invalidateLocal('scan-miss');
      CoverImage.invalidateLocal('scan-hit');
    });
    expect(await CoverImage.thumbnailBytes(missing), isNull);
    expect(await CoverImage.thumbnailBytes(loaded), [2]);
    expect(await CoverImage.thumbnailBytes(missing), isNull);
    CoverImage.retryAfterScan(
      const LocalScanSnapshot(
        id: 'rescan-cover',
        phase: LocalScanPhase.completed,
        automatic: true,
      ),
    );
    expect(await CoverImage.thumbnailBytes(missing), [3]);
    expect(await CoverImage.thumbnailBytes(loaded), [2]);
    expect(reads, 3);
  });

  testWidgets('手动扫描无标签变化也替换已缓存的系统专辑图，保留独立加载的封面', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('app.echo.platform/library');
    var reads = 0, otherReads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'artwork');
      return Uint8List.fromList([++reads]);
    });
    const local = CoverArt(3, localTrackId: 'mediastore:16');
    final other = CoverArt(
      4,
      loadBytes: (_) async => Uint8List.fromList([++otherReads]),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      CoverImage.invalidateLocal(local.localTrackId!);
    });
    expect(await CoverImage.thumbnailBytes(local), [1]);
    expect(await CoverImage.thumbnailBytes(other), [1]);
    CoverImage.retryAfterScan(
      const LocalScanSnapshot(
        id: 'folder-scan',
        phase: LocalScanPhase.queryingMediaStore,
      ),
    );
    expect(await CoverImage.thumbnailBytes(local), [1]);
    const manual = LocalScanSnapshot(
      id: 'folder-scan',
      phase: LocalScanPhase.completed,
    );
    CoverImage.retryAfterScan(manual);
    expect(await CoverImage.thumbnailBytes(local), [2]);
    CoverImage.retryAfterScan(manual);
    expect(await CoverImage.thumbnailBytes(local), [2]);
    CoverImage.retryAfterScan(
      const LocalScanSnapshot(
        id: 'changed-scan',
        phase: LocalScanPhase.completed,
        automatic: true,
        updatedCount: 1,
      ),
    );
    expect(await CoverImage.thumbnailBytes(local), [3]);
    expect(await CoverImage.thumbnailBytes(other), [1]);
    expect(otherReads, 1);
  });

  testWidgets('换图后晚到的旧封面不会覆盖新的缓存', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('app.echo.platform/library');
    final responses = <Completer<Uint8List>>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, 'artwork');
      final pending = Completer<Uint8List>();
      responses.add(pending);
      return pending.future;
    });
    const art = CoverArt(77, localTrackId: 'pending-cover');
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      CoverImage.invalidateLocal('pending-cover');
    });
    final old = CoverImage.thumbnailBytes(art);
    CoverImage.invalidateLocal('pending-cover');
    final current = CoverImage.thumbnailBytes(art);
    expect(responses, hasLength(2));
    responses.last.complete(Uint8List.fromList([2]));
    expect(await current, [2]);
    responses.first.complete(Uint8List.fromList([1]));
    expect(await old, [1]);
    expect(await CoverImage.thumbnailBytes(art), [2]);
    expect(responses, hasLength(2));
  });

  test('超过 48 张未完成封面时，回到首行仍复用同一读取', () async {
    final pending = List.generate(64, (_) => Completer<Uint8List?>());
    var reads = 0;
    final covers = List.generate(
      64,
      (i) => CoverArt(
        i,
        loadBytes: (_) {
          reads++;
          return pending[i].future;
        },
      ),
    );
    final first = covers.map(CoverImage.thumbnailBytes).toList();
    final back = CoverImage.thumbnailBytes(covers.first);
    expect(back, same(first.first));
    expect(reads, 64);
    for (final request in pending) {
      request.complete(null);
    }
    await Future.wait(first);
    await CoverImage.thumbnailBytes(covers.last);
    expect(reads, 64);
    await CoverImage.thumbnailBytes(covers.first);
    expect(reads, 65, reason: '完成后仍按容量淘汰');
  });

  // pump 只在已有请求时绘制。用 120 个时间片观察这组控件实际请求的帧。
  Future<int> framesInSecond(WidgetTester tester) async {
    var frames = 0;
    var counting = true;
    void count(Duration _) {
      if (!counting) return;
      frames++;
      tester.binding.addPostFrameCallback(count);
    }

    tester.binding.addPostFrameCallback(count);
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 8334));
    }
    counting = false;
    return frames;
  }

  testWidgets('首页和播放页合并进度和装饰帧，暂停后无持续帧请求', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    // 稳态采样不包含初次进入播放页时手势提示的定时淡出。
    await tester.pumpWidget(
      EchoApp(
        preview: true,
        pageMemory: PageMemory(values: const {'player/gestures-shown': true}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    if (!player.playing) player.toggle();

    Future<int> steadyFrames() async {
      await tester.pump();
      // 先让路由、换色和暂停减速完成。
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return framesInSecond(tester);
    }

    expect(await steadyFrames(), inInclusiveRange(28, 33));
    await tester.tap(
      find.descendant(of: mini, matching: find.text(player.track!.title)),
    );
    expect(await steadyFrames(), inInclusiveRange(28, 33));
    expect(find.byType(PlayerPage), findsOneWidget);
    player.toggle();
    expect(await steadyFrames(), 0);
  });

  testWidgets('迷你播放控件按需调度，离屏和后台停表，前台恢复', (tester) async {
    var reads = 0;
    Future<void> show(bool visible) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TickerMode(
          enabled: visible,
          child: Row(
            children: [
              const SpinningDisc(cover: CoverArt(5), playing: true),
              const EqBars(playing: true),
              PlayPauseRing(
                playing: true,
                progress: () => ++reads / 1000,
                color: Colors.white,
                onToggle: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await show(true);
    await tester.pump(const Duration(seconds: 1));
    reads = 0;
    final frames = await framesInSecond(tester);
    final playingReads = reads;
    await show(false);
    await tester.pump();
    final offscreen = reads;
    await tester.pump(const Duration(seconds: 1));
    expect(reads, offscreen);
    await show(true);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    final inactive = reads;
    await tester.pump(const Duration(seconds: 1));
    final background = reads;
    lifecycle(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 120));
    expect(reads, greaterThan(background));
    expect(frames, inInclusiveRange(28, 33));
    expect(playingReads, inInclusiveRange(9, 11));
    expect(background, inactive);
  });

  testWidgets('全屏封面印刷动效暂停后停帧，恢复时继续', (tester) async {
    Future<void> show(bool playing) => tester.pumpWidget(
      ArtworkPrint(
        look: LegacyLyricsLook.pixelMosaic,
        cover: const CoverArt(7),
        background: Colors.black,
        playing: playing,
        animate: true,
      ),
    );
    await show(true);
    await tester.pump();
    await show(false);
    await tester.pump();
    final idle = await framesInSecond(tester);
    await show(true);
    final playing = await framesInSecond(tester);
    expect(idle, 0);
    expect(playing, inInclusiveRange(28, 31));
  });

  testWidgets('流光暂停后停帧，恢复播放后继续，关闭动效时静止', (tester) async {
    final line = ValueNotifier(0);
    addTearDown(line.dispose);
    var cover = const CoverArt(1);
    Future<void> show(
      bool playing, {
      bool reduced = false,
      bool calm = false,
    }) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: MotionPreference(
          calm: calm,
          child: Builder(
            builder: (context) {
              return const AuroraBackdrop().build(
                context,
                LyricsBackdropScene(
                  cover: cover,
                  hue: cover.hue,
                  colors: EchoColors.dark,
                  line: line,
                  playing: playing,
                ),
              );
            },
          ),
        ),
      ),
    );
    Future<int> count(int frames) async {
      final painter = tester
          .widget<CustomPaint>(find.byType(CustomPaint))
          .painter!;
      var calls = 0;
      void onPaint() => calls++;
      painter.addListener(onPaint);
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      painter.removeListener(onPaint);
      return calls;
    }

    await show(true);
    final frames = await framesInSecond(tester);
    final playing = await count(60);
    await show(false);
    await count(100);
    final paused = await count(60);
    final idle = tester.binding.transientCallbackCount;
    cover = const CoverArt(2);
    await show(false);
    expect(await count(100), greaterThan(0));
    expect(tester.binding.transientCallbackCount, 0);
    await show(true);
    final resumed = await count(60);
    await show(true, calm: true);
    final calm = await count(60);
    await show(true, reduced: true);
    line.value++;
    final reduced = await count(60);
    expect(playing, inInclusiveRange(29, 30));
    expect(paused, 0);
    expect(idle, 0);
    expect(resumed, inInclusiveRange(29, 30));
    expect(calm, inInclusiveRange(14, 15));
    expect(reduced, 0);
    expect(frames, inInclusiveRange(28, 31));
  });

  testWidgets('流光取色与迷你封面共用本地缩略图请求，换图后重新读取', (tester) async {
    const art = CoverArt(2, localTrackId: 'sample');
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final sizes = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sizes.add(call.arguments['size'] as int);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await Future.wait([CoverImage.thumbnailBytes(art), CoverPalette.of(art)]);
    final reads = sizes.length;
    CoverImage.invalidateLocal('sample');
    await CoverPalette.of(art);
    expect(reads, 1);
    expect(sizes, [128, 128]);
  });

  Future<Uint8List> testPng(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final image = await createTestImage(
          width: 1200,
          height: 800,
          cache: false,
        );
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return data!.buffer.asUint8List();
      }))!;

  testWidgets('曲库快速滚动时跳过途经的封面，停下后读齐可见行', (tester) async {
    final png = await testPng(tester);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final reads = <int>[];
    final covers = List.generate(
      100,
      (index) => CoverArt(
        index,
        loadBytes: (_) async {
          reads.add(index);
          return png;
        },
      ),
    );
    // 各曲目返回同一张测试图，提前解码一次，避免依赖真实解码线程的时序。
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    await tester.runAsync(
      () => CoverImage.preload(
        context,
        covers.first,
        56 * tester.view.devicePixelRatio,
      ),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            height: 360,
            child: ListView.builder(
              controller: controller,
              itemExtent: 72,
              itemCount: covers.length,
              scrollCacheExtent: const ScrollCacheExtent.pixels(0),
              itemBuilder: (_, i) => Center(
                child: SizedBox.square(
                  dimension: 56,
                  child: CoverImage(covers[i]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(reads, [0, 1, 2, 3, 4]);
    Future<void> scrollTo(double offset) async {
      reads.clear();
      final scroll = controller.animateTo(
        offset,
        duration: const Duration(milliseconds: 480),
        curve: Curves.linear,
      );
      await tester.pump();
      for (var i = 0; i < 32; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.position.isScrollingNotifier.value, isFalse);
      await scroll;
      await tester.pump();
      final images = tester.widgetList<RawImage>(find.byType(RawImage));
      expect(images.where((image) => image.image != null), hasLength(5));
    }

    await scrollTo(40 * 72);
    expect(reads, unorderedEquals([40, 41, 42, 43, 44]));
    await scrollTo(0);
    expect(reads, isEmpty);
  });

  testWidgets('三倍屏列表预载和显示共用缩略图，限制超大源图的解码尺寸', (tester) async {
    final sizes = <int>[];
    final png = await testPng(tester);
    final art = CoverArt(
      3,
      loadBytes: (size) async {
        sizes.add(size);
        return png;
      },
    );
    Widget frame(Widget child) => MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 3),
      child: Center(child: SizedBox.square(dimension: 56, child: child)),
    );
    await tester.pumpWidget(frame(const SizedBox()));
    final context = tester.element(find.byType(Center));
    await tester.runAsync(() => CoverImage.preload(context, art, 168));
    await tester.pumpWidget(frame(CoverImage(art)));
    await tester.pump();
    final decoded = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect(sizes, [192]);
    expect((decoded.width, decoded.height), (192, 128));
  });
}
