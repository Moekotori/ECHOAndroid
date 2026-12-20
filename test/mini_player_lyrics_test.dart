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
    settings.set('miniTranslation', false);
    settings.set('outsideTranslation', true);
    await tester.pumpAndSettle();
    expect(find.text('译文'), findsNothing);
    player.seek(const Duration(seconds: 2));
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

  testWidgets('迷你播放条副标题显示当前句，关掉后回到歌手', (tester) async {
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
