import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_mobile/features/lyrics/styles/terminal_style.dart';
import 'package:echo_mobile/features/lyrics/word_effect.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MaterialApp(home: _Preview()));

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _watch = Stopwatch()..start();
  var _base = const Duration(seconds: 16);
  var _terminal = Uri.base.queryParameters['style'] == 'terminal';
  var _effect = WordEffect.parse(Uri.base.queryParameters['effect']);
  late final _clock = LyricsClock(
    lines: sampleLyrics,
    position: () => _base + _watch.elapsed,
  )..active = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF16151C),
    body: GestureDetector(
      onDoubleTap: () => setState(() => _terminal = !_terminal),
      onLongPress: () => setState(
        () => _effect =
            WordEffect.values[(_effect.index + 1) % WordEffect.values.length],
      ),
      child: LyricsView(
        wordEffect: _effect,
        lines: sampleLyrics,
        clock: _clock,
        style: _terminal ? const TerminalLyrics() : const AuroraLyrics(),
        surface: const LyricsSurface(
          ink: Color(0xFFF4F1EA),
          dim: Color(0xFFF4F1EA),
          accent: Color(0xFFFFB4A8),
        ),
        fontSize: 24,
        onSeek: (at) {
          _base = at;
          _watch.reset();
          _clock.sync();
        },
      ),
    ),
  );
}
