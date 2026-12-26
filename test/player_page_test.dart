import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/cover_crossfade.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/player/metro_player.dart';
import 'package:echo_mobile/features/player/phosphor_player.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/balance/channel_slider.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_style_page.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/backdrops/artwork_print.dart';
import 'package:echo_mobile/features/lyrics/backdrops/full_cover_surface.dart';
import 'package:echo_mobile/features/lyrics/styles/groove_record.dart';
import 'package:echo_mobile/features/lyrics/styles/legacy_lyrics_look.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/legacy_transport.dart';
import 'package:echo_mobile/features/player/scrapbook_artwork.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/record_sleeve.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_mobile/features/player/signal_path_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式下打开播放页，检查播放设置、信号路径、队列、投送和歌词。
/// 进度条与唱片一直在动，所以用固定时长 pump。
void main() {
  testWidgets('播放页：播放方式、信号路径、队列、投送与歌词', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> closeSheet() async {
      await tester.tapAt(const Offset(200, 40));
      await step();
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await step();

    await tester.tap(
      find.descendant(of: find.byType(MiniPlayer), matching: find.text('南方姑娘')),
    );
    await step();
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.text('本机 · 全部歌曲'), findsOneWidget);
    expect(
      find.textContaining('Bit-Perfect', findRichText: true),
      findsOneWidget,
    );

    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    expect(player.playMode, PlayMode.loopAll);
    await tester.tap(find.bySemanticsLabel('播放方式：列表循环'));
    await step();
    expect(player.playMode, PlayMode.smartRadio);
    await tester.tap(find.bySemanticsLabel('播放方式：本地智能电台'));
    await step();
    expect(player.playMode, PlayMode.sequential);
    expect(find.text('顺序播放'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('播放设置'));
    await step();
    // 播放速度先是开关，打开后才出现滑块和「保持原音高」。
    final speedSwitch = find.descendant(
      of: find.ancestor(of: find.text('播放速度'), matching: find.byType(Row)),
      matching: find.byType(EchoSwitch),
    );
    expect(find.byType(ChannelSlider), findsNothing);
    await tester.tap(speedSwitch);
    await step();
    // 「保持原音高」关掉即 NC。
    final keepPitch = find.descendant(
      of: find.ancestor(of: find.text('保持原音高'), matching: find.byType(Row)),
      matching: find.byType(EchoSwitch),
    );
    await tester.tap(keepPitch);
    await step();
    expect(player.nightcore, isTrue);
    expect(player.speed, 1);
    // 细轨滑块上点到 1.05× 的位置，松手后才下发。
    final track = tester.getRect(find.byType(ChannelSlider));
    await tester.tapAt(
      Offset(
        track.left + 4 + (track.width - 8) * (1.05 - .5) / 1.5,
        track.center.dy,
      ),
    );
    await step();
    expect(player.speed, 1.05);
    await tester.tap(keepPitch);
    await step();
    expect(player.nightcore, isFalse);
    expect(player.speed, 1.05);
    // 关掉开关即恢复 1.00×，滑块收起。
    await tester.tap(speedSwitch);
    await step();
    expect(player.speed, 1);
    expect(find.byType(ChannelSlider), findsNothing);
    // 播放过渡是三选一；选中淡入淡出后下方出现时长。
    expect(find.text('播放过渡'), findsOneWidget);
    final gapless = find.text('无缝播放');
    expect(gapless, findsOneWidget);
    expect(find.text('均衡器'), findsNothing);
    expect(find.text('播放页外观'), findsOneWidget);
    final settings = SettingsScope.read(tester.element(find.text('播放过渡')));
    await tester.tap(find.text('智能过渡'));
    await step();
    expect(settings.flag('smartTransition'), isTrue);
    expect(settings.flag('trackFade'), isFalse);
    final outro = find.text('保留完整尾奏');
    final limit = find.text('限制重叠时长并在无法混音时淡化');
    for (final option in [outro, limit]) {
      final toggle = find.descendant(
        of: find.ancestor(of: option, matching: find.byType(Row)),
        matching: find.byType(EchoSwitch),
      );
      expect(toggle, findsOneWidget);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await step();
    }
    expect(settings.flag('keepOutro'), isTrue);
    expect(settings.flag('trackFade'), isTrue);
    expect(settings.flag('smartTransition'), isTrue);
    expect(find.text('淡化时长'), findsOneWidget);
    await tester.ensureVisible(gapless);
    await step();
    await tester.tap(find.text('淡入淡出'));
    await step();
    expect(settings.flag('trackFade'), isTrue);
    expect(settings.flag('smartTransition'), isFalse);
    expect(find.text('淡化时长'), findsOneWidget);
    await tester.tap(gapless);
    await step();
    expect(settings.flag('trackFade'), isFalse);
    expect(settings.flag('smartTransition'), isFalse);
    expect(find.text('淡化时长'), findsNothing);

    final trackInfo = find.text('曲目信息');
    await tester.ensureVisible(trackInfo);
    await tester.tap(trackInfo);
    await step();
    expect(find.text('音质'), findsOneWidget);
    expect(find.text('流派'), findsOneWidget);
    expect(find.text('民谣'), findsOneWidget);
    expect(find.text('文件夹'), findsOneWidget);
    expect(find.text('时间轴'), findsOneWidget);
    await closeSheet();

    await tester.tap(find.textContaining('Bit-Perfect', findRichText: true));
    await step();
    expect(find.text('信号路径'), findsOneWidget);
    expect(find.text('USB 独占'), findsOneWidget);
    final bitPerfectSwitch = find.descendant(
      of: find.widgetWithText(SignalControlRow, 'Bit-Perfect'),
      matching: find.byType(EchoSwitch),
    );
    final eqRow = find.widgetWithText(SignalControlRow, '均衡器');
    expect(eqRow, findsNothing);
    await tester.tap(bitPerfectSwitch);
    await step();
    expect(eqRow, findsOneWidget);
    await tester.tap(bitPerfectSwitch);
    await step();
    expect(eqRow, findsNothing);
    await closeSheet();

    await tester.tap(find.bySemanticsLabel('播放队列').last);
    await step();
    expect(find.text('播放队列'), findsWidgets);
    expect(find.text('接下来'), findsOneWidget);
    expect(gapless, findsOneWidget);
    await closeSheet();

    await tester.tap(find.bySemanticsLabel('投送到其他设备'));
    await step();
    await tester.tap(find.text('书房 PC'));
    await tester.pump(const Duration(seconds: 2));
    await step();
    expect(find.text('正在 书房 PC 播放'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-360, 0));
    await step();
    expect(find.text('（前奏）'), findsNothing);
    expect(find.text('如果明天下雨'), findsWidgets);
  });

  testWidgets('播放页停稳后盖住外壳，下拉途中露出，弹回后再盖住', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 升起途中外壳还在后面。
    expect(find.byType(MiniPlayer), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerPage), findsOneWidget);
    // 停稳后外壳留在树里但不再绘制，动画时钟也随之停下。
    expect(find.byType(MiniPlayer), findsNothing);
    expect(find.byType(MiniPlayer, skipOffstage: false), findsOneWidget);

    final gesture = await tester.startGesture(const Offset(200, 30));
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    expect(find.byType(MiniPlayer), findsOneWidget);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.byType(MiniPlayer), findsNothing);

    // 播放页自带提示层，页里发的轻提示看得见。
    showEchoToast(tester.element(find.byType(PlayerPage)), '队列已变化');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('队列已变化'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));

    // 拉得够远：收起，回到外壳。
    await tester.dragFrom(const Offset(200, 30), const Offset(0, 260));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
  });

  testWidgets('进场停稳后歌词页已建好并停在当前行，离屏时停下动画', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 升起途中不建歌词页，不拖慢进场。预先建好的那一页在视口外的缓存区，
    // 查找时要算上台下的。
    final view = find.byType(LyricsView, skipOffstage: false);
    expect(view, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    // 停稳后歌词页已在隔壁建好：翻页的首帧不必现建，列表已对齐当前行。
    expect(view, findsOneWidget);
    expect(TickerMode.valuesOf(tester.element(view)).enabled, isFalse);
    final lyrics = tester.widget<LyricsView>(view);
    void expectCurrentAligned() {
      final viewport = tester.getRect(
        find.descendant(
          of: view,
          matching: find.byType(CustomScrollView, skipOffstage: false),
          skipOffstage: false,
        ),
      );
      final line = find.descendant(
        of: view,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is LyricText && widget.line.index == lyrics.clock.value,
          skipOffstage: false,
        ),
        skipOffstage: false,
      );
      expect(
        tester.getCenter(line).dy,
        closeTo(viewport.top + viewport.height * lyrics.style.anchor, 1),
      );
    }

    expectCurrentAligned();

    // 离屏时换行直接对齐，不留着滚动动画等露出时再追。先暂停，位置不再自己走。
    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    if (player.playing) player.toggle();
    player.seek(lyrics.lines[lyrics.lines.length ~/ 2].at);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(lyrics.clock.value, greaterThan(0));
    expectCurrentAligned();

    await tester.drag(find.byType(PageView), const Offset(-360, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(TickerMode.valuesOf(tester.element(view)).enabled, isTrue);
    expectCurrentAligned();

    final clock = lyrics.clock;
    expect(clock.active, isFalse, reason: '暂停时仍可定位，无需轮询');
    expect(clock.running.value, isFalse);
    player.toggle();
    await tester.pump();
    expect(clock.active, isTrue);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    final background = clock.active;
    player.seek(lyrics.lines.last.at);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(clock.running.value, isTrue);
    expect(background, isFalse);
    expect(clock.value, lyrics.lines.length - 1);

    // 翻回封面页，歌词页留着但停下。
    await tester.drag(find.byType(PageView), const Offset(360, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(view, findsOneWidget);
    expect(TickerMode.valuesOf(tester.element(view)).enabled, isFalse);
  });

  testWidgets('流光横滑途中暂停远行模糊，停稳和取消后恢复', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    final page = tester.widget<PageView>(find.byType(PageView)).controller!;
    final view = find.byType(LyricsView, skipOffstage: false);
    final clock = tester.widget<LyricsView>(view).clock;
    final blur = find.descendant(
      of: view,
      matching: find.byWidgetPredicate(
        (w) => w is ImageFiltered && w.enabled,
        skipOffstage: false,
      ),
      skipOffstage: false,
    );
    final swipe = await tester.startGesture(const Offset(345, 330));
    await swipe.moveBy(const Offset(-30, 0));
    await swipe.moveBy(const Offset(-230, 0));
    await tester.pump();
    expect(page.page, inExclusiveRange(0, 1));
    expect(blur, findsNothing);
    expect(clock.running.value, isTrue);
    await swipe.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(page.page, 1);
    expect(blur, findsWidgets);

    final back = await tester.startGesture(const Offset(75, 330));
    await back.moveBy(const Offset(30, 0));
    await back.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(page.page, inExclusiveRange(0, 1));
    expect(blur, findsNothing);
    await back.cancel();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(page.page, 1);
    expect(blur, findsWidgets);
    expect(tester.widget<LyricsView>(view).clock, same(clock));
    expect(tester.takeException(), isNull);
  });

  testWidgets('在标题上横滑翻到歌词页，在顶部标题条上横滑翻回', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    final title = find.text(player.track!.title).hitTestable();
    expect(pages.page, 0);

    await tester.drag(title.first, const Offset(-300, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(pages.page, 1);

    await tester.drag(title.first, const Offset(300, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(pages.page, 0);
  });

  testWidgets('换歌的封面色过渡期间播放页不逐帧重建', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final page = tester.element(find.byType(PlayerPage));
    final player = PlayerScope.read(page);
    final before = player.track!.cover.hue;
    var rebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element == page) rebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    player.next();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    debugOnRebuildDirtyWidget = null;
    expect(player.track!.cover.hue, isNot(before));
    // 换歌和读到歌词各重建一两次；过渡的九百毫秒约五十多帧，不应逐帧跟着。
    expect(rebuilds, lessThan(10));
  });

  testWidgets('换歌时新封面在不透明的旧封面上淡入，封面不跳位，标题交替过渡', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final page = find.byType(PlayerPage);
    final player = PlayerScope.read(tester.element(page));
    // 封面页上最小的那个是封面本身，大的是背景里的模糊封面。
    Finder artwork() {
      final all =
          find
              .descendant(of: page, matching: find.byType(CoverCrossfade))
              .evaluate()
              .toList()
            ..sort((a, b) => a.size!.width.compareTo(b.size!.width));
      return find.byElementPredicate((e) => e == all.first);
    }

    final oldTitle = player.track!.title;
    player.next();
    final newTitle = player.track!.title;
    expect(newTitle, isNot(oldTitle));

    var sawBoth = false;
    final rects = <Rect>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      rects.add(tester.getRect(artwork()));
      final layers = tester
          .widgetList<FadeTransition>(
            find.descendant(
              of: artwork(),
              matching: find.byType(FadeTransition),
            ),
          )
          .toList();
      if (layers.length == 2) {
        sawBoth = true;
        expect(layers.first.opacity.value, 1, reason: '旧封面垫底不淡出');
        // 旧标题向上淡出得快，只在开头几帧还在。
        if (i < 4) expect(find.text(oldTitle), findsWidgets);
      }
    }
    expect(sawBoth, isTrue);
    await tester.pump(const Duration(seconds: 1));
    // 歌词行出现或撤掉时封面逐帧挪位，不整段跳开再跳回。
    for (var i = 1; i < rects.length; i++) {
      expect(
        (rects[i].top - rects[i - 1].top).abs(),
        lessThan(6),
        reason: 'frame $i',
      );
    }
    expect(tester.getRect(artwork()), rects.last);
    expect(
      find.descendant(of: artwork(), matching: find.byType(CoverImage)),
      findsOneWidget,
    );
    expect(find.text(newTitle), findsWidgets);
  });

  testWidgets('新增旧版样式可预览，封面与歌词共用样式和时间轴', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
    }

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    final settings = SettingsController();
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    await tester.tap(find.byType(MiniPlayer));
    await step();
    final page = find.byType(PlayerPage);
    final player = PlayerScope.read(tester.element(page));
    if (player.playing) player.toggle();

    await tester.tap(find.bySemanticsLabel('播放设置'));
    await step();
    final appearance = find.text('播放页外观');
    await tester.ensureVisible(appearance);
    await tester.tap(appearance);
    await step();
    final styles = find.byType(LyricsStylePage);
    final scrollable = find.descendant(
      of: styles,
      matching: find.byType(Scrollable),
    );
    final spiral = find.text('唱槽螺旋');
    await tester.scrollUntilVisible(spiral, 250, scrollable: scrollable.first);
    await step();
    expect(
      find.descendant(of: styles, matching: find.byType(GrooveRecord)),
      findsOneWidget,
    );
    await tester.tap(spiral);
    expect(settings.text(LyricsAppearance.styleKey), 'groove_spiral');
    final nav = Navigator.of(tester.element(styles));
    nav.pop();
    await step();
    nav.pop();
    await step();

    for (final look in LegacyLyricsLook.values) {
      settings.set(LyricsAppearance.styleKey, look.id);
      await step();
      expect(find.byType(LegacyTransport), findsOneWidget, reason: look.id);
      if (look.isFullBleed && look != LegacyLyricsLook.fullCover) {
        expect(
          tester.widget<ArtworkPrint>(find.byType(ArtworkPrint)).look,
          look,
        );
      }
      if (look == LegacyLyricsLook.fullCover) {
        expect(find.byType(FullCoverSurface), findsOneWidget);
      }
      await tester.tap(find.byTooltip('歌词').hitTestable());
      await step();
      if (look == LegacyLyricsLook.grooveSpiral) {
        final stage = tester.widget<GrooveLyricsStage>(
          find.byType(GrooveLyricsStage),
        );
        expect(find.byType(GrooveRecord), findsWidgets);
        expect(stage.clock.lines, isNotEmpty);
        final before = stage.clock.value;
        player.seek(stage.clock.lines.last.at);
        await step();
        expect(stage.clock.value, greaterThan(before));
      } else {
        final lyrics = tester.widget<LyricsView>(find.byType(LyricsView));
        expect(lyrics.style.name, look.id);
        expect(lyrics.lines, isNotEmpty);
      }
      if (look == LegacyLyricsLook.scrapbook) {
        expect(find.byType(ScrapbookLyricHeading), findsOneWidget);
      }
      expect(tester.takeException(), isNull, reason: look.id);
      await tester.tap(find.byTooltip('显示歌曲详情').hitTestable());
      await step();
    }
  });

  testWidgets('地铁线路接管整页并可换乘，沉浸和唱片内页共用播放时间轴', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    final settings = SettingsController();
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    await tester.tap(find.byType(MiniPlayer));
    await step();

    await tester.tap(find.bySemanticsLabel('播放设置'));
    await step();
    final appearance = find.text('播放页外观');
    await tester.ensureVisible(appearance);
    await tester.tap(appearance);
    await step();
    expect(find.byType(LyricsStylePage), findsOneWidget);
    await tester.tap(find.text('地铁线路'));
    expect(settings.text(LyricsAppearance.styleKey), '地铁线路');
    final navigation = Navigator.of(
      tester.element(find.byType(LyricsStylePage)),
    );
    navigation.pop();
    await step();
    navigation.pop();
    await step();

    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    if (player.playing) player.toggle();
    // 地铁线路没有歌词页：整页是线路图，点下一站换乘到那首歌。
    expect(find.byType(MetroPlayer), findsOneWidget);
    expect(find.byType(LyricsView), findsNothing);
    expect(find.text('本站'), findsOneWidget);
    final before = player.track!.id;
    await tester.tap(find.text('下一站'));
    await step();
    expect(player.track!.id, isNot(before));
    expect(find.text('本站'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 终端接管整页：歌词按 tail -f 追加，功能键直接控制播放。
    settings.set(LyricsAppearance.styleKey, '终端');
    await step();
    expect(find.byType(PhosphorPlayer), findsOneWidget);
    expect(find.byType(LyricsView), findsNothing);
    expect(
      find.textContaining('tail -f lyrics.lrc', findRichText: true),
      findsWidgets,
    );
    final wasPlaying = player.playing;
    await tester.tap(
      find.descendant(
        of: find.byType(PhosphorPlayer),
        matching: find.text(wasPlaying ? 'Pause' : 'Play'),
      ),
    );
    await step();
    expect(player.playing, !wasPlaying);
    expect(tester.takeException(), isNull);

    for (final style in ['沉浸风格', '唱片内页']) {
      settings.set(LyricsAppearance.styleKey, style);
      await step();
      if (style == '唱片内页') {
        final cover = find.byType(RecordSleeveCover);
        expect(cover, findsOneWidget);
        expect(find.text('ECHO'), findsOneWidget);
        expect(find.byType(RecordSleeveTrackText), findsOneWidget);
        expect(tester.widget<SeekLine>(find.byType(SeekLine)).sleeve, isTrue);
        final queue = find.descendant(
          of: cover,
          matching: find.bySemanticsLabel('播放队列'),
        );
        final more = find.descendant(
          of: cover,
          matching: find.bySemanticsLabel('播放设置'),
        );
        expect(tester.getCenter(queue).dy, tester.getCenter(more).dy);
      }
      final lyricsButton = find.byTooltip('歌词');
      expect(lyricsButton.hitTestable(), findsOneWidget, reason: style);
      await tester.tap(lyricsButton);
      await step();
      if (style == '唱片内页') await step(); // 封面先等双击判定，再启动翻页。
      expect(find.byTooltip('显示歌曲详情'), findsOneWidget, reason: style);
      expect(find.byType(LyricsView), findsOneWidget);
      final lyrics = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(lyrics.style.name, style);
      expect(lyrics.lines, isNotEmpty);
      await tester.tap(find.byTooltip('显示歌曲详情'));
      await step();
      expect(find.byTooltip('歌词'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
