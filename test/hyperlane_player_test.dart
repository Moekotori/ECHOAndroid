import 'dart:async';
import 'dart:typed_data';

import 'package:echo_mobile/design/bit_perfect.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_frame.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_look.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_preview.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_stage.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_style_page.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_mobile/features/player/signal_path_sheet.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_catbot_signal.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _song = Track(
  id: '1',
  title: '夜行列车',
  artist: '样例歌手',
  album: '站台',
  duration: Duration(minutes: 3),
  cover: CoverArt(3),
  quality: AudioQuality.lossless('FLAC'),
  indexKey: 'Y',
);
const _lines = [
  LyricLine(
    Duration(seconds: 2),
    '车窗之外',
    translation: 'Outside',
    romanization: 'che chuang',
    words: [
      LyricWord(Duration(seconds: 2), '车窗'),
      LyricWord(Duration(seconds: 4), '之外'),
    ],
    end: Duration(seconds: 7),
  ),
  LyricLine(Duration(seconds: 10), '夜色温柔', end: Duration(seconds: 16)),
];

class _Playback extends Fake implements LocalPlayback {
  final updates = StreamController<LocalPlaybackSnapshot>.broadcast(sync: true);
  @override
  Stream<LocalPlaybackSnapshot> get state => updates.stream;
}

void main() {
  test('一秒内慢速背景只刷新约 30 次，频谱断流后停止通知，恢复后自动唤醒', () {
    final frame = HyperlaneFrame();
    addTearDown(frame.dispose);
    var spectrum = 0, sky = 0;
    frame.addListener(() => spectrum++);
    frame.sky.addListener(() => sky++);
    final signal = SampleCatbotSignal(duration: _song.duration);
    for (var i = 0; i < 60; i++) {
      frame.advance(signal, Duration(milliseconds: 90000 + i * 17), 1 / 60);
      if (i == 0) {
        expect(frame.lift.value, greaterThan(0));
        expect(frame.lift.value, lessThan(frame.pulse));
      }
    }
    expect(spectrum, 60);
    expect(sky, inInclusiveRange(29, 31));
    for (var i = 0; i < 30; i++) {
      frame.advance(null, Duration.zero, .08);
    }
    expect(frame.resting, isTrue);
    expect(frame.lift.value, 0);
    final idle = (spectrum, sky, frame.time);
    frame.advance(null, Duration.zero, .08);
    expect((spectrum, sky, frame.time), idle);
    frame.advance(signal, const Duration(seconds: 90), 1 / 60);
    expect(frame.resting, isFalse);
    expect(spectrum, idle.$1 + 1);
    expect(sky, idle.$2 + 1);
  });

  test('频谱同一低音不重复触发，断流后停止推进并释放峰值', () {
    final frame = HyperlaneFrame();
    addTearDown(frame.dispose);
    final signal = SampleCatbotSignal(duration: _song.duration);
    const at = Duration(seconds: 90);
    frame.advance(signal, at, .033);
    expect(frame.pulse, greaterThan(0));
    for (var i = 0; i < 12; i++) {
      final pulse = frame.pulse;
      frame.advance(signal, at, .033);
      expect(frame.pulse, lessThan(pulse));
      for (var k = 0; k < HyperlaneFrame.bands; k++) {
        expect(frame.peaks[k], greaterThanOrEqualTo(frame.levels[k]));
      }
    }
    final phase = frame.phase;
    for (var i = 0; i < 32; i++) {
      frame.advance(null, at, .08);
    }
    expect(frame.phase, phase);
    expect(frame.energy, lessThan(.001));
    expect(frame.peaks, everyElement(lessThan(.001)));
    frame.reset();
    expect(frame.time, 0);
  });

  late SettingsController settings;
  late PlayerController player;
  late PlayerOptions options;
  void createSession({LocalPlayback? playback}) {
    settings = SettingsController(
      initial: {
        'lyricsStyle': 'hyperlaneSp',
        'translation': true,
        'lyricsPronunciation': true,
      },
    );
    player = PlayerController(playback: playback);
    options = PlayerOptions(player: player, targets: [CastTarget.local]);
    addTearDown(() {
      options.dispose();
      player.dispose();
      settings.dispose();
    });
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
  }

  Future<void> show(WidgetTester tester, Widget home) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Material(child: home),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  PlayerPage page([List<LyricLine> lines = _lines]) => PlayerPage(
    config: PlayerPageConfig(
      options: options,
      lyrics: (_) async => lines,
      onOpenLink: () {},
    ),
  );

  testWidgets('Android 频谱首帧唤醒舞台，切换样式复用订阅，直通立即撤回', (tester) async {
    const channel = MethodChannel('app.echo.platform/playback/dsp-spectrum');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final playback = _Playback();
    addTearDown(() {
      unawaited(playback.updates.close());
    });
    createSession(playback: playback);
    void route(LocalAudioOutput output) {
      playback.updates.add(
        LocalPlaybackSnapshot(
          trackId: '1',
          title: _song.title,
          artist: _song.artist,
          duration: _song.duration,
          playing: true,
          output: output,
          exclusive: output == LocalAudioOutput.bitPerfect,
        ),
      );
    }

    route(LocalAudioOutput.system);
    await show(tester, page());
    final frame = tester
        .widget<HyperlaneStage>(find.byType(HyperlaneStage))
        .frame;
    expect(calls, ['listen']);
    expect(frame.energy, 0);
    final bands = Float64List(64)..fillRange(0, 64, -24);
    // 例如切到另一款整页播放器时，过渡期内新旧页面短暂同时读取频谱。
    var arrivals = 0;
    final extraReader = watchDspSpectrum().listen((_) => arrivals++);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'maxHz': 20000,
        'before': bands,
        'after': bands,
        'clippedSamples': 0,
      }),
      (_) {},
    );
    for (final look in HyperlaneLook.values) {
      settings.set('lyricsStyle', look.name);
      await tester.pump(const Duration(milliseconds: 17));
      expect(frame.levels, everyElement(greaterThan(0)));
    }
    expect(arrivals, 1);
    unawaited(extraReader.cancel());
    await settle(tester);
    expect(
      tester.widget<HyperlaneStage>(find.byType(HyperlaneStage)).frame,
      same(frame),
    );
    expect(calls, ['listen']);
    route(LocalAudioOutput.bitPerfect);
    await settle(tester);
    expect(calls, ['listen', 'cancel']);
    expect(frame.energy, 0);
    expect(frame.resting, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('样式页只筛选分类，选中后按 PC ID 保存', (tester) async {
    createSession();
    settings.set(LyricsAppearance.styleKey, '流光');
    await show(tester, const LyricsStylePage());
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -620));
    await settle(tester);
    await tester.tap(find.text('Hyperlane').hitTestable());
    await settle(tester);
    expect(settings.text(LyricsAppearance.styleKey), '流光');
    expect(find.byType(HyperlanePreview), findsNWidgets(4));
    expect(find.text('流光'), findsNothing);
    for (final label in ['Hyperlane SP', '星流', '折光翻页', '镜面脉冲']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('折光翻页'));
    await settle(tester);
    expect(settings.text(LyricsAppearance.styleKey), 'prismFlip');
    await tester.tap(find.text('经典'));
    await settle(tester);
    expect(find.byType(HyperlanePreview), findsNothing);
    expect(find.text('流光'), findsOneWidget);
    expect(settings.text(LyricsAppearance.styleKey), 'prismFlip');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SP 点按封面轮换三种背景，暂停和切换样式保留选择', (tester) async {
    createSession();
    player.play(_song, from: const Duration(seconds: 3));
    await show(tester, page());
    await tester.tap(find.bySemanticsLabel('暂停'));
    await settle(tester);
    const key = HyperlaneSpMode.key;
    final toggle = find.bySemanticsLabel('切换光轨背景');
    final stage = tester.widget<HyperlaneStage>(find.byType(HyperlaneStage));
    final time = stage.frame.time;
    expect(settings.text(key), 'tunnel');
    for (final mode in ['glass', 'echo', 'tunnel', 'glass']) {
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 80));
      expect(settings.text(key), mode);
    }
    await settle(tester);
    expect(stage.frame.time, time);
    settings.set('lyricsStyle', 'starflow');
    await settle(tester);
    expect(toggle, findsNothing);
    settings.set('lyricsStyle', 'hyperlaneSp');
    await settle(tester);
    expect(find.byKey(const ValueKey(HyperlaneSpMode.glass)), findsOneWidget);
    expect(player.playing, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('镜面脉冲从竖屏旋转到横屏时复用封面解码尺寸', (tester) async {
    createSession();
    final requests = <int>[];
    final track = Track(
      id: _song.id,
      title: _song.title,
      artist: _song.artist,
      album: _song.album,
      duration: _song.duration,
      quality: _song.quality,
      indexKey: _song.indexKey,
      cover: CoverArt(
        11,
        loadBytes: (size) async {
          requests.add(size);
          return null;
        },
      ),
    );
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
    addTearDown(tester.view.reset);
    settings.set('lyricsStyle', 'mirrorPulse');
    player.play(track);
    await show(tester, page());
    expect(requests, contains(768));
    final before = requests.toList();
    tester.view.physicalSize = const Size(1688, 780);
    await tester.binding.setSurfaceSize(const Size(844, 390));
    await settle(tester);
    expect(
      tester.widget<HyperlaneStage>(find.byType(HyperlaneStage)).wide,
      isTrue,
    );
    expect(requests, before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('四个舞台共用播控和逐字时钟，横竖屏切换、翻片与展开歌词', (tester) async {
    createSession();
    player.play(_song, from: const Duration(seconds: 3));
    await show(tester, page());
    HyperlaneStage stage() =>
        tester.widget<HyperlaneStage>(find.byType(HyperlaneStage));
    final clock = stage().clock;
    for (final look in HyperlaneLook.values) {
      settings.set(LyricsAppearance.styleKey, look.name);
      await settle(tester);
      expect(stage().look, look);
      expect(stage().clock, same(clock));
      expect(find.byType(SeekLine), findsOneWidget);
      expect(
        tester.widget<SeekLine>(find.byType(SeekLine)).gradient,
        stage().ink.rail,
      );
      expect(find.byType(BitPerfectBadge), findsOneWidget);
      expect(find.text('Outside'), findsOneWidget);
      final sung = tester
          .widgetList<LyricText>(find.byType(LyricText))
          .map((w) => w.line);
      expect(sung.map((line) => line.text), ['车窗之外', 'che chuang']);
      expect(sung.map((line) => line.sweep), everyElement(isNotNull));
      settings.set('highlightRomanization', false);
      await tester.pump();
      expect(find.text('che chuang'), findsOneWidget);
      expect(
        tester.widget<LyricText>(find.byType(LyricText)).line.sweep,
        isNotNull,
      );
      settings.set('highlightRomanization', true);
      await tester.pump();
      expect(stage().frame.energy, greaterThan(0));
      await tester.binding.setSurfaceSize(const Size(740, 340));
      await settle(tester);
      expect(stage().wide, isTrue);
      if (look == HyperlaneLook.prismFlip) {
        final flip = find.bySemanticsLabel('翻转封面');
        await tester.tap(flip);
        await settle(tester);
        expect(tester.widget<Semantics>(flip).properties.toggled, isTrue);
      }
      await tester.binding.setSurfaceSize(const Size(320, 568));
      await settle(tester);
      expect(stage().wide, isFalse);
    }
    final frame = stage().frame;
    await tester.tap(find.bySemanticsLabel('暂停'));
    await settle(tester);
    expect(player.playing, isFalse);
    final frozen = frame.time;
    await tester.pump(const Duration(milliseconds: 500));
    expect(frame.time, frozen);
    player.seek(const Duration(seconds: 8));
    await settle(tester);
    expect(find.byType(LyricText), findsNothing);
    expect(frame.energy, 0);
    player.seek(const Duration(seconds: 12));
    await settle(tester);
    await tester.tap(find.text('夜色温柔'));
    await settle(tester);
    expect(
      tester.widget<LyricsView>(find.byType(LyricsView)).clock,
      same(clock),
    );
    await tester.tap(find.bySemanticsLabel('显示歌曲详情'));
    await settle(tester);
    expect(stage().clock, same(clock));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('翻面和歌词展开中途点回，沿原进度返回，隐藏时停用频谱', (tester) async {
    createSession();
    settings.set('lyricsStyle', 'prismFlip');
    player.play(_song, from: const Duration(seconds: 3));
    await show(tester, page());
    for (final seconds in [12, 3, 12, 3]) {
      player.seek(Duration(seconds: seconds));
      await tester.pump(const Duration(milliseconds: 36));
    }
    await settle(tester);
    expect(find.text('Outside'), findsOneWidget);
    final flip = find.bySemanticsLabel('翻转封面');
    final open = find.byKey(const ValueKey('open'));
    await tester.tap(flip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(open, findsOneWidget);
    await tester.tap(flip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(open, findsNothing);
    final stage = tester.widget<HyperlaneStage>(find.byType(HyperlaneStage));
    await tester.tap(find.bySemanticsLabel('歌词'));
    await tester.pump();
    final before = stage.frame.time;
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LyricsView), findsOneWidget);
    expect(stage.frame.time, before);
    await tester.tap(find.bySemanticsLabel('显示歌曲详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 145));
    expect(find.byType(LyricsView), findsNothing);
    expect(stage.frame.time, greaterThan(before));
    expect(
      tester.widget<HyperlaneStage>(find.byType(HyperlaneStage)).clock,
      same(stage.clock),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('小屏点直通文字打开信号路径，关掉直通后两处同步取消金色文字', (tester) async {
    createSession();
    player.play(_song);
    await show(tester, page());
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await settle(tester);
    final label = find.descendant(
      of: find.byType(BitPerfectBadge),
      matching: find.text('Bit-Perfect'),
    );
    expect(tester.getSize(label), tester.getSize(find.byType(BitPerfectBadge)));
    expect(
      tester.widget<Text>(label).style?.color,
      BitPerfectBadge.accent(tester.element(label)),
    );
    await tester.tap(label);
    await settle(tester);
    expect(find.byType(SignalPathView), findsOneWidget);
    expect(find.byType(BitPerfectBadge), findsNWidgets(2));
    final control = find.descendant(
      of: find.widgetWithText(SignalControlRow, 'Bit-Perfect'),
      matching: find.byType(EchoSwitch),
    );
    await tester.ensureVisible(control);
    await settle(tester);
    expect(
      tester.widget<EchoSwitch>(control).activeColor,
      BitPerfectBadge.accent(tester.element(control)),
    );
    await tester.tap(control);
    await settle(tester);
    expect(settings.flag('bitPerfect'), isFalse);
    expect(find.byType(BitPerfectBadge), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('无词时保持播控，后台和投送时停止频谱', (tester) async {
    createSession();
    player.play(_song);
    await show(tester, page(const []));
    final frame = tester
        .widget<HyperlaneStage>(find.byType(HyperlaneStage))
        .frame;
    expect(frame.energy, greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    final time = frame.time;
    await tester.pump(const Duration(seconds: 1));
    expect(frame.time, time);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(frame.time, greaterThan(time));
    options.target = const CastTarget(
      id: 'pc',
      name: 'PC',
      detail: '',
      icon: Icons.computer,
    );
    await settle(tester);
    expect(frame.energy, 0);
    expect(find.byType(BitPerfectBadge), findsNothing);
    expect(find.byType(SeekLine), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('歌词'));
    await settle(tester);
    expect(find.text('这首歌还没有歌词'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
