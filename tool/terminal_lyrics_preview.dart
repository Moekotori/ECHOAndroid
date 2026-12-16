import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_page.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:material_ui/material_ui.dart';

/// Terminal Code 独立预览：样例歌词 + 本地秒表模拟播放，用与正式版相同的页面。
///
/// `?theme=light` 看浅色，`?sync=line` 看只有行时间的打字效果，
/// `?lyrics=none` 看没有歌词，`?lyrics=loading` 看读取中。
void main() => runApp(const _App());

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Uri.base.queryParameters['theme'] == 'light'
          ? Brightness.light
          : Brightness.dark,
    ),
    home: const _Preview(),
  );
}

const _tracks = [
  TerminalTrack(
    id: 'a',
    title: '站台',
    artist: '样例歌手',
    album: '冬天很短',
    format: 'FLAC 24/96',
  ),
  TerminalTrack(id: 'b', title: '没有名字的歌', artist: '样例歌手', format: 'FLAC'),
  TerminalTrack(id: 'c', title: '河边', artist: '另一位歌手', format: 'AAC 256k'),
];
const _modes = ['loop all', 'loop one', 'shuffle', 'in order'];

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _query = Uri.base.queryParameters;
  final _watch = Stopwatch()..start();
  var _base = const Duration(seconds: 15);
  var _track = 0, _mode = 0;
  late final List<LyricLine> _lines = switch (_query['lyrics']) {
    'none' || 'loading' => const [],
    _ when _query['sync'] == 'line' => [
      for (final l in sampleLyrics) LyricLine(l.at, l.text),
    ],
    _ => sampleLyrics,
  };
  late var _clock = _newClock();

  Duration get _position => _base + _watch.elapsed;

  LyricsClock _newClock() =>
      LyricsClock(lines: _lines, position: () => _position)..active = true;

  void _switch(int delta) {
    _clock.dispose();
    setState(() {
      _track = (_track + delta) % _tracks.length;
      _base = Duration.zero;
      _watch.reset();
      _clock = _newClock();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TerminalLyricsPage(
      track: _tracks[_track],
      lines: _lines,
      lyricsLoading: _query['lyrics'] == 'loading',
      clock: _clock,
      playing: _watch.isRunning,
      duration: const Duration(minutes: 3, seconds: 52),
      upNext: [
        for (var i = 1; i < 4; i++) _tracks[(_track + i) % _tracks.length],
      ],
      mode: _modes[_mode],
      signal: const TerminalSignal(
        verdict: 'Bit-Perfect',
        path: 'FLAC 24/96 → USB DAC · 24 bit / 96 kHz',
        pure: true,
      ),
      commands: [
        TerminalCommand('/queue', 'Show the play queue', () {}),
        TerminalCommand(
          '/cast',
          'Play on another device',
          () {},
          value: 'this phone',
        ),
        TerminalCommand(
          '/signal',
          'Inspect the signal path',
          () {},
          value: 'Bit-Perfect',
        ),
        TerminalCommand(
          '/mode',
          'Change play mode',
          _cycle,
          value: _modes[_mode],
        ),
        TerminalCommand('/settings', 'Sleep timer, EQ and lyrics style', () {}),
      ],
      onToggle: () => setState(() {
        if (_watch.isRunning) {
          _base = _position;
          _watch
            ..stop()
            ..reset();
        } else {
          _watch.start();
        }
      }),
      onPrevious: () => _switch(-1),
      onNext: () => _switch(1),
      onSeek: (at) => setState(() {
        _base = at;
        _watch.reset();
        _clock.sync();
      }),
      onClose: () {},
      onCycleMode: _cycle,
      onOpenQueue: () {},
      onOpenSignal: () {},
      onMore: () {},
    ),
  );

  void _cycle() => setState(() => _mode = (_mode + 1) % _modes.length);
}
