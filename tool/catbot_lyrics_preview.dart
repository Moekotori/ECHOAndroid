import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_page.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/preview/sample_catbot_signal.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:material_ui/material_ui.dart';

/// CatBot:3 手机版独立预览：样例歌词、样例频谱与本地秒表模拟播放，用与正式版相同的页面。
///
/// `?theme=dark` 看反相配色，`?t=95` 从第 95 秒开始，`?paused=1` 停在暂停，
/// `?lyrics=none|loading` 看没有歌词与读取中，`?translation=0` 关译文。
void main() => runApp(const CatbotPreviewApp());

class CatbotPreviewApp extends StatelessWidget {
  const CatbotPreviewApp({super.key, this.query});

  /// 截图测试用；为空时读地址栏参数。
  final Map<String, String>? query;

  @override
  Widget build(BuildContext context) {
    final q = query ?? Uri.base.queryParameters;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: q['theme'] == 'dark' ? Brightness.dark : Brightness.light,
      ),
      home: _Preview(q),
    );
  }
}

const _tracks = [
  CatbotTrack(
    id: 'a',
    title: '站台',
    artist: '样例歌手',
    album: '冬天很短',
    quality: '24 bit / 96 kHz',
    codec: 'FLAC',
    output: 'Bit-Perfect',
  ),
  CatbotTrack(
    id: 'b',
    title: '没有名字的歌（Live at the Riverside Hall）',
    artist: '样例歌手',
    album: '冬天很短',
    quality: '16 bit / 44.1 kHz',
    codec: 'FLAC',
    output: 'system mixer',
  ),
  CatbotTrack(
    id: 'c',
    title: '河边',
    artist: '另一位歌手',
    quality: '44.1 kHz',
    codec: 'AAC 256k',
  ),
];

const _translations = {
  '傍晚的风吹过站台': 'Evening wind sweeps across the platform',
  '列车还没有来': 'The train has not come yet',
  '你把围巾绕了两圈': 'You wrapped your scarf around twice',
  '说今年冬天会很短': 'And said this winter would be short',
  '如果明天下雨': 'If it rains tomorrow',
  '就在屋檐下多等一会': "We'll wait a little longer under the eaves",
  '如果明天放晴': 'If tomorrow clears up',
  '就去河边走一走': "We'll take a walk down by the river",
};

const _modes = ['loop all', 'loop one', 'shuffle', 'in order'];
const _duration = Duration(minutes: 4, seconds: 22);

class _Preview extends StatefulWidget {
  const _Preview(this.query);
  final Map<String, String> query;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late final _q = widget.query;
  final _watch = Stopwatch();
  late var _base = Duration(seconds: int.tryParse(_q['t'] ?? '') ?? 30);
  var _track = 0, _mode = 0;
  final _signal = SampleCatbotSignal(duration: _duration);
  late final List<LyricLine> _lines = switch (_q['lyrics']) {
    'none' || 'loading' => const [],
    _ => [
      for (final l in sampleLyrics)
        _translations[l.text] == null
            ? l
            : l.copyWith(translation: _translations[l.text]),
    ],
  };
  late var _clock = _newClock();

  @override
  void initState() {
    super.initState();
    if (_q['paused'] != '1') _watch.start();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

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
    body: CatbotLyricsPage(
      track: _tracks[_track],
      cover: CoverImage(CoverArt(_track * 3 + 2), radius: 0, border: false),
      lines: _lines,
      lyricsLoading: _q['lyrics'] == 'loading',
      translation: _q['translation'] != '0',
      clock: _clock,
      signal: _signal,
      playing: _watch.isRunning,
      duration: _duration,
      mode: _modes[_mode],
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
      onCycleMode: () => setState(() => _mode = (_mode + 1) % _modes.length),
      onOpenQueue: () {},
      onMore: () {},
    ),
  );
}
