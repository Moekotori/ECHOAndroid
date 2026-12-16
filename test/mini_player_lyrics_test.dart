import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/mini_lyrics.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
    player.seek(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Current line'), findsNothing);
    expect(find.text('Artist'), findsOneWidget);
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
    final line = find.descendant(of: mini, matching: find.text('傍晚的风吹过站台'));
    expect(line, findsOneWidget);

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
