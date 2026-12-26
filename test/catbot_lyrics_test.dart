import 'dart:async';
import 'dart:typed_data';

import 'package:echo_mobile/features/lyrics/catbot/catbot_instruments.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_page.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_signal.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/styles/catbot_style.dart';
import 'package:echo_mobile/features/player/catbot_live_signal.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Quiet extends CatbotSignal {
  @override
  Float32List get waveform => Float32List.fromList([.2, .6, .9, .4]);
  @override
  double? get bpm => 120;
  @override
  bool spectrum(Duration at, Float32List out) {
    out.fillRange(0, out.length, .5);
    return true;
  }

  @override
  double bass(Duration at) => .5;
}

const _lines = [
  LyricLine(Duration(seconds: 10), '傍晚的风吹过站台', translation: 'Evening wind'),
  LyricLine(Duration(seconds: 20), '列车还没有来'),
];

void main() {
  test('CatBot:3 is registered and owns the player', () {
    final look = LyricsAppearance.resolve(style: CatbotLyrics.id);
    expect(look.style, isA<CatbotLyrics>());
    expect(look.style.ownsPlayer, isTrue);
  });

  Future<List<Duration>> pump(
    WidgetTester tester, {
    List<LyricLine> lines = _lines,
    bool loading = false,
    bool playing = true,
    Size? size,
    VoidCallback? onNext,
    Duration at = const Duration(seconds: 12),
  }) async {
    tester.view.physicalSize = size ?? const Size(1080, 2340);
    tester.view.devicePixelRatio = size == null ? 2.75 : 1;
    addTearDown(tester.view.reset);
    final clock = LyricsClock(lines: lines, position: () => at);
    addTearDown(clock.dispose);
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatbotLyricsPage(
            track: const CatbotTrack(
              id: 'a',
              title: '站台',
              artist: '样例歌手',
              album: '冬天很短',
              quality: '24 bit / 96 kHz',
              codec: 'FLAC',
              output: 'Bit-Perfect',
            ),
            cover: const ColoredBox(color: Color(0xFF203040)),
            lines: lines,
            clock: clock,
            signal: _Quiet(),
            lyricsLoading: loading,
            playing: playing,
            duration: const Duration(minutes: 4),
            mode: 'loop all',
            onToggle: () {},
            onPrevious: () {},
            onNext: onNext ?? () {},
            onSeek: seeks.add,
            onClose: () {},
            onCycleMode: () {},
            onOpenQueue: () {},
            onMore: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    return seeks;
  }

  testWidgets('shows the current line, its translation and the next line', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('傍晚的风吹过站台'), findsOneWidget);
    expect(find.text('Evening wind'), findsOneWidget);
    expect(find.text('列车还没有来'), findsOneWidget);
    expect(find.text('LYRICS  //  LINE 01 / 02'), findsOneWidget);
    expect(find.text('Bit-Perfect'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says when lyrics are missing or still loading', (tester) async {
    await pump(tester, lines: const []);
    expect(find.text('LYRICS  //  NO LYRICS'), findsOneWidget);
    await pump(tester, lines: const [], loading: true);
    expect(find.text('LYRICS  //  LOADING'), findsOneWidget);
  });

  testWidgets('暂停后频谱回落停帧，暂停定位和恢复播放仍会更新', (tester) async {
    await pump(tester);
    await pump(tester, playing: false);
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final frame = tester
        .widget<CatbotWaveform>(find.byType(CatbotWaveform))
        .frame;
    var updates = 0;
    frame.addListener(() => updates++);
    await tester.pump(const Duration(milliseconds: 200));
    expect(updates, 0);
    await pump(tester, playing: false, at: const Duration(seconds: 20));
    expect(find.text('00:20.00'), findsWidgets);
    await pump(tester);
    updates = 0;
    await tester.pump(const Duration(milliseconds: 100));
    expect(updates, greaterThan(0));
  });

  testWidgets('CatBot 波形先按下再被第二指打断，不提交延迟到达的点按或拖动', (tester) async {
    final seeks = await pump(tester);
    final wave = tester.getRect(find.byType(CatbotWaveform));
    final at = wave.bottomCenter - const Offset(0, 8);
    for (final drag in [false, true]) {
      final first = await tester.startGesture(at);
      final second = await tester.startGesture(const Offset(8, 8));
      await second.up();
      if (drag) await first.moveBy(const Offset(55, 0));
      await first.up();
      await tester.pump();
      expect(seeks, isEmpty);
    }
    await tester.tapAt(at);
    await tester.pump();
    expect(seeks, [const Duration(minutes: 2)]);
  });

  for (final size in [const Size(320, 568), const Size(568, 320)]) {
    testWidgets('CatBot 大字号 $size 能看歌词、拖进度并切歌', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var next = 0;
      final seeks = await pump(tester, size: size, onNext: () => next++);
      final wave = find.byType(CatbotWaveform);
      final rect = tester.getRect(wave);
      expect(rect.bottom, lessThanOrEqualTo(size.height));
      await tester.tap(find.bySemanticsLabel('Next'));
      await tester.pump();
      expect(next, 1);
      await tester.ensureVisible(find.text('傍晚的风吹过站台'));
      await tester.pump();
      expect(find.text('傍晚的风吹过站台').hitTestable(), findsOneWidget);
      final finger = await tester.startGesture(rect.center);
      await finger.moveBy(const Offset(44, 0));
      await finger.moveBy(const Offset(25, 0));
      await finger.up();
      await tester.pump();
      expect(seeks.single, greaterThan(const Duration(minutes: 2)));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tapping the waveform seeks once, on release', (tester) async {
    final seeks = await pump(tester);
    expect(find.text('00:12.00'), findsWidgets);
    final wave = tester.getRect(find.byType(CatbotWaveform));
    await tester.tapAt(Offset(wave.center.dx, wave.bottom - 8));
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(
      seeks.single.inSeconds,
      inInclusiveRange(100, 140),
      reason: 'the middle of a 4-minute track',
    );
  });

  test('live spectrum maps native dB bands onto the stage bars', () async {
    final frames = StreamController<DspSpectrumFrame?>.broadcast();
    final stage = LiveCatbotSignal(frames: frames.stream, fitSourceBands: true)
      ..listening = true;
    var arrivals = 0;
    final signal = LiveCatbotSignal(
      frames: frames.stream,
      onFrame: () => arrivals++,
    )..listening = true;
    addTearDown(() {
      stage.dispose();
      signal.dispose();
      frames.close();
    });
    final out = Float32List(56);
    expect(signal.spectrum(Duration.zero, out), isFalse);
    DspSpectrumFrame frame(double db, {int n = 64, int maxHz = 20000}) => (
      maxHz: maxHz,
      before: List.filled(n, db),
      after: List.filled(n, db),
      clippedSamples: 0,
      outputPeakDbfs: null,
      outputRmsDbfs: null,
      inputRmsDbfs: null,
      outputLeftPeakDbfs: null,
      outputRightPeakDbfs: null,
    );
    frames.add(frame(-10));
    await Future<void>.delayed(Duration.zero);
    expect(signal.spectrum(Duration.zero, out), isTrue);
    // 20 Hz 在原生频带（30 Hz 起）之外，中段顶满。
    expect(out.first, 0);
    expect(out[28], closeTo(1, 1e-6));
    final columns = Float32List(67);
    expect(stage.spectrum(Duration.zero, columns), isTrue);
    expect(columns, everyElement(1));
    expect(signal.hasFrame, isTrue);
    expect(arrivals, 1);
    // 原生带数、最高频率和绘制带数变化后都要重新定位，不能沿用旧帧的峰值。
    frames.add(frame(-41, n: 32, maxHz: 4000));
    await Future<void>.delayed(Duration.zero);
    expect(signal.spectrum(Duration.zero, out), isTrue);
    expect(out[28], closeTo(.5, 1e-6));
    expect(out[46], 0);
    final resized = Float32List(67);
    expect(signal.spectrum(Duration.zero, resized), isTrue);
    expect(resized[33], closeTo(.5, 1e-6));
    expect(resized.last, 0);
    // Hyperlane 按有效频带重排，窄带设备也不会在高频端留出一段死区。
    expect(stage.spectrum(Duration.zero, columns), isTrue);
    expect(columns, everyElement(closeTo(.5, 1e-6)));
    expect(arrivals, 2);
    frames.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(signal.hasFrame, isFalse);
    expect(arrivals, 2);
    expect(signal.spectrum(Duration.zero, out), isFalse);
    expect(stage.spectrum(Duration.zero, columns), isFalse);
    final ordered = frame(-72);
    ordered.after.first = -10;
    ordered.after.last = -41;
    frames.add(ordered);
    await Future<void>.delayed(Duration.zero);
    expect(stage.spectrum(Duration.zero, columns), isTrue);
    expect(columns.first, 1);
    expect(columns[33], 0);
    expect(columns.last, .5);
  });
}
