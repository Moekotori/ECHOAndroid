import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../connect/hub/cast_outputs.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_appearance.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_view.dart';
import '../lyrics/word_effect.dart';
import '../settings/settings_controller.dart';
import 'player_sheet.dart';

Future<void> showLanCastLyrics(
  BuildContext context,
  CastOutputs cast,
  Future<List<LyricLine>> Function(Track) loadLyrics,
) => showPlayerSheet<void>(
  context,
  title: context.l10n.lyrics,
  tall: true,
  builder: (context) => ListenableBuilder(
    listenable: cast,
    builder: (context, _) => switch (cast.nowPlaying) {
      final track? => _CastLyrics(
        key: ValueKey(track.id),
        track: track,
        cast: cast,
        loadLyrics: loadLyrics,
      ),
      null => const SizedBox.shrink(),
    },
  ),
);

class _CastLyrics extends StatefulWidget {
  const _CastLyrics({
    super.key,
    required this.track,
    required this.cast,
    required this.loadLyrics,
  });

  final Track track;
  final CastOutputs cast;
  final Future<List<LyricLine>> Function(Track) loadLyrics;

  @override
  State<_CastLyrics> createState() => _CastLyricsState();
}

class _CastLyricsState extends State<_CastLyrics> {
  LyricsClock? _clock;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<LyricLine> lines;
    try {
      lines = await widget.loadLyrics(widget.track);
    } on Exception {
      lines = const [];
    }
    if (!mounted) return;
    setState(() {
      _clock = LyricsClock(
        lines: lines,
        position: () => Duration(
          milliseconds: widget.cast.active?.positionAt(DateTime.now()) ?? 0,
        ),
      );
      _syncClock();
    });
  }

  void _syncClock() {
    _clock?.active =
        TickerMode.valuesOf(context).enabled &&
        widget.cast.active?.playing == true;
    _clock?.sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncClock();
  }

  @override
  void didUpdateWidget(_CastLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncClock();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  // 读取中、无歌词与歌词之间淡入淡出，高度一起过渡。
  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    return Swap(
      resize: true,
      alignment: Alignment.topCenter,
      child: KeyedSubtree(
        key: ValueKey<Object>(
          clock == null
              ? 'loading'
              : clock.lines.isEmpty
              ? 'empty'
              : clock,
        ),
        child: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final clock = _clock;
    if (clock == null) {
      return const SizedBox(
        height: 100,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (clock.lines.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(context.l10n.noLyricsForTrack),
      );
    }
    final settings = context
        .dependOnInheritedWidgetOfExactType<SettingsScope>()
        ?.notifier;
    final appearance = LyricsAppearance.resolve(
      style: settings?.text(LyricsAppearance.styleKey) ?? '',
    );
    final colors = EchoColors.of(context);
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .40).clamp(120.0, 400.0),
      child: LyricsView(
        lines: clock.lines,
        clock: clock,
        style: appearance.style,
        surface: appearance.backdrop.surface(colors, widget.track.cover.hue),
        fontSize: settings?.number('lyricsSize') ?? 24,
        centered: settings?.flag('centerLyrics') ?? false,
        wordHighlight: settings?.flag('wordHighlight') ?? true,
        wordEffect: WordEffect.parse(settings?.text(WordEffect.key) ?? ''),
        onSeek: (position) => widget.cast.seek(position.inMilliseconds),
      ),
    );
  }
}
