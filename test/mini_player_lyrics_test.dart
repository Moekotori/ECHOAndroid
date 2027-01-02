import 'dart:async';

import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/player/mini_lyric_scroll.dart';
import 'package:echo_mobile/features/player/mini_lyrics.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('同一首歌补全专辑和时长后刷新迷你栏，晚到的旧歌词不能覆盖新结果', (tester) async {
    Track track(String album, int seconds) => Track(
      id: 'metadata',
      title: 'Title',
      artist: 'Artist',
      album: album,
      duration: Duration(seconds: seconds),
      quality: const AudioQuality.lossless('FLAC'),
      cover: const CoverArt(1),
      indexKey: 'T',
    );
    final input = ValueNotifier<(String, int)>(('', 0));
    final player = PlayerController()..play(track('', 30));
    if (player.playing) player.toggle();
    player.seek(Duration.zero);
    final settings = SettingsController(initial: {'miniLyrics': true});
    addTearDown(player.dispose);
    addTearDown(settings.dispose);
    addTearDown(input.dispose);
    final pending = Completer<List<LyricLine>>();
    final reads = <(String, int)>[];
    Future<List<LyricLine>> load(Track track) async {
      reads.add((track.album, track.duration.inSeconds));
      if (track.album.isEmpty) return pending.future;
      return [
        LyricLine(
          Duration.zero,
          '${track.album} ${track.duration.inSeconds}',
          end: const Duration(seconds: 10),
        ),
      ];
    }

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerScope(
          player: player,
          child: SettingsScope(
            settings: settings,
            child: ValueListenableBuilder(
              valueListenable: input,
              builder: (context, value, _) => MiniLyricLine(
                track: track(value.$1, value.$2),
                load: load,
                fallback: 'Artist',
                style: const TextStyle(),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Artist'), findsOneWidget);
    input.value = ('Album', 0);
    await tester.pumpAndSettle();
    expect(find.text('Album 0'), findsOneWidget);
    input.value = ('Album', 30);
    await tester.pumpAndSettle();
    expect(find.text('Album 30'), findsOneWidget);
    pending.complete(const [
      LyricLine(Duration.zero, 'Old', end: Duration(seconds: 10)),
    ]);
    settings.set('miniTranslation', true);
    player.seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Album 30'), findsOneWidget);
    expect(find.text('Old'), findsNothing);
    expect(reads, [('', 0), ('Album', 0), ('Album', 30)]);
  });

  testWidgets('长句随歌曲进度滚动，暂停后保持位置', (tester) async {
    const text = 'This lyric is much longer than the width of the mini player';
    var now = Duration.zero;
    final clock = LyricsClock(
      lines: const [LyricLine(Duration.zero, text, end: Duration(seconds: 6))],
      position: () => now,
    );
    addTearDown(clock.dispose);
    Widget line(bool playing) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 120,
          height: 24,
          child: MiniLyricScroll(
            text: text,
            style: const TextStyle(fontSize: 14),
            clock: clock,
            index: 0,
            playing: playing,
            speed: 1,
          ),
        ),
      ),
    );
    await tester.pumpWidget(line(true));
    final start = tester.getTopLeft(find.text(text)).dx;
    now = const Duration(seconds: 3);
    await tester.pump(now);
    final mid = tester.getTopLeft(find.text(text)).dx;
    expect(mid, lessThan(start - 30));
    await tester.pumpWidget(line(false));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(find.text(text)).dx, closeTo(mid, .1));
  });

  testWidgets('迷你播放条刷新手选歌词，纯文本和行尾之后显示歌手', (tester) async {
    const track = Track(
      id: 'manual',
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      duration: Duration(seconds: 10),
      quality: AudioQuality.lossless('FLAC'),
      cover: CoverArt(1),
      indexKey: 'S',
    );
    final player = PlayerController()..play(track);
    if (player.playing) player.toggle();
    final settings = SettingsController(initial: {'miniLyrics': true});
    addTearDown(player.dispose);
    addTearDown(settings.dispose);
    var lines = const [LyricLine(LyricLine.untimed, 'Untimed words')];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerScope(
          player: player,
          child: SettingsScope(
            settings: settings,
            child: MiniLyricLine(
              track: track,
              load: (_) async => lines,
              fallback: track.artist,
              style: const TextStyle(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Artist'), findsOneWidget);
    expect(find.text('Untimed words'), findsNothing);
    lines = const [
      LyricLine(Duration.zero, 'Current line', end: Duration(seconds: 1)),
    ];
    player.refreshLyrics(track.id);
    await tester.pumpAndSettle();
    expect(find.text('Current line'), findsOneWidget);
    settings.set('miniTranslation', true);
    lines = const [
      LyricLine(
        Duration.zero,
        '青い箱',
        translation: 'aoi hako',
        romanization: 'aoi hako',
        alternates: [LyricAlternate('translation', '蓝盒子', language: 'zh')],
      ),
    ];
    player.refreshLyrics(track.id);
    await tester.pumpAndSettle();
    expect(find.text('蓝盒子'), findsOneWidget);
    expect(find.text('aoi hako'), findsNothing);
    lines = const [
      LyricLine(
        Duration.zero,
        'Current line',
        translation: '译文',
        end: Duration(seconds: 1),
      ),
    ];
    player.refreshLyrics(track.id);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('译文')).dy,
      greaterThan(tester.getTopLeft(find.text('Current line')).dy),
    );
    // A timed gap and an explicit empty LRC row should both keep the
    // last lyric, including its translation. Seeking back must recompute it.
    lines = [
      ...lines,
      const LyricLine(Duration(seconds: 2), ''),
      const LyricLine(
        Duration(seconds: 3),
        'Next line',
        translation: 'Next line',
        romanization: 'Reading',
        end: Duration(seconds: 4),
      ),
    ];
    player.refreshLyrics(track.id);
    for (final ms in [1500, 2500, 3200, 2100]) {
      player.seek(Duration(milliseconds: ms));
      await tester.pumpAndSettle();
      expect(
        find.text(ms == 3200 ? 'Next line' : 'Current line'),
        findsOneWidget,
      );
      expect(find.text('译文'), ms == 3200 ? findsNothing : findsOneWidget);
      expect(find.text('Reading'), ms == 3200 ? findsOneWidget : findsNothing);
      expect(find.text('Artist'), findsNothing);
    }
    settings.set('miniTranslation', false);
    settings.set('outsideTranslation', true);
    await tester.pumpAndSettle();
    expect(find.text('译文'), findsNothing);
    player.seek(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Current line'), findsNothing);
    expect(find.text('Artist'), findsOneWidget);
  });

  test('旧译文偏好迁移后允许单独关闭迷你栏翻译', () {
    final settings = SettingsController(initial: {'outsideTranslation': true});
    addTearDown(settings.dispose);
    expect(settings.flag('miniTranslation'), isTrue);
    settings.restorePreferences({'outsideTranslation': false});
    expect(settings.flag('miniTranslation'), isFalse);
    settings.restorePreferences({
      'outsideTranslation': true,
      'miniTranslation': false,
    });
    expect(settings.flag('outsideTranslation'), isTrue);
    expect(settings.flag('miniTranslation'), isFalse);
  });

  testWidgets('迷你播放条优先显示当前句，关掉后回到歌手', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    if (player.playing) player.toggle();
    player.seek(const Duration(seconds: 19));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final line = find.descendant(
      of: mini,
      matching: find.byWidgetPredicate(
        (widget) => widget is LyricText && widget.line.text == '傍晚的风吹过站台',
      ),
    );
    expect(line, findsOneWidget);
    final title = find.descendant(
      of: mini,
      matching: find.text(player.track!.title),
    );
    expect(tester.getCenter(line).dy, lessThan(tester.getCenter(title).dy));
    final lyric = tester.widget<MiniLyricScroll>(
      find.ancestor(of: line, matching: find.byType(MiniLyricScroll)),
    );
    expect(lyric.style.fontSize, greaterThanOrEqualTo(15));
    final progress = tester.widget<LyricText>(line).line.sweep!;
    expect(progress.value, inExclusiveRange(0, 8));
    player.seek(const Duration(milliseconds: 19750));
    final before = progress.value;
    await tester.pump();
    expect(progress.value, greaterThan(before));

    SettingsScope.read(tester.element(mini)).set('miniLyrics', false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(line, findsNothing);
    expect(
      find.descendant(of: mini, matching: find.text(player.track!.artist)),
      findsOneWidget,
    );
  });
}
