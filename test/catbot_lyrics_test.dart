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
    Duration at = const Duration(seconds: 12),
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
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
            onNext: () {},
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
    final frames = StreamController<DspSpectrumFrame?>();
    final signal = LiveCatbotSignal(frames: frames.stream)..listening = true;
    addTearDown(() {
      signal.dispose();
      frames.close();
    });
    final out = Float32List(56);
    expect(signal.spectrum(Duration.zero, out), isFalse);
    DspSpectrumFrame frame(double db) => (
      maxHz: 20000,
      before: List.filled(64, db),
      after: List.filled(64, db),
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
    frames.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(signal.spectrum(Duration.zero, out), isFalse);
  });
}
