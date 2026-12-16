import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_page.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:material_ui/material_ui.dart';

/// 「消息」样式独立预览：样例歌词 + 本地秒表模拟播放，用与正式版相同的页面。
///
/// `?t=36.6` 从第 36.6 秒开始并暂停；`?theme=light` 看浅色；`?sync=line` 看只有行时间的打字；
/// `?lyrics=none|loading|plain` 看没有歌词、读取中和不带时间的歌词。
///
/// flutter build web -t tool/chat_lyrics_preview.dart -o <目录>
void main() => runApp(const _App());

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    final light = Uri.base.queryParameters['theme'] == 'light';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: ThemeData(
        brightness: light ? Brightness.light : Brightness.dark,
        extensions: [light ? EchoColors.light : EchoColors.dark],
      ),
      home: const _Preview(),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _query = Uri.base.queryParameters;
  final _watch = Stopwatch();
  late var _base = Duration(
    milliseconds: ((double.tryParse(_query['t'] ?? '') ?? 16) * 1000).round(),
  );
  bool? _favorite = false;
  late final List<LyricLine> _lines = switch (_query['lyrics']) {
    'none' || 'loading' => const [],
    'plain' => [
      for (final l in sampleLyrics) LyricLine(const Duration(days: -1), l.text),
    ],
    _ when _query['sync'] == 'line' => [
      for (final l in sampleLyrics) LyricLine(l.at, l.text),
    ],
    _ => sampleLyrics,
  };
  late final _clock = LyricsClock(lines: _lines, position: () => _position)
    ..active = true;

  Duration get _position => _base + _watch.elapsed;

  @override
  void initState() {
    super.initState();
    if (_query['t'] == null) _watch.start();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatLyricsPage(
    title: '站台',
    artist: '样例歌手',
    album: '冬天很短',
    cover: const CoverArt(9),
    hue: const CoverArt(9).hue,
    lines: _lines,
    lyricsLoading: _query['lyrics'] == 'loading',
    clock: _clock,
    playing: _watch.isRunning,
    duration: const Duration(minutes: 3, seconds: 52),
    favorite: _favorite,
    onFavorite: (v) => setState(() => _favorite = v),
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
    onPrevious: () {},
    onNext: () {},
    onSeek: (at) => setState(() {
      _base = at;
      _watch.reset();
      _clock.sync();
    }),
    onClose: () {},
    onMore: () {},
  );
}
