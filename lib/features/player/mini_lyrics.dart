import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/word_effect.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';
import 'mini_lyric_scroll.dart';

/// 迷你播放条的副标题：有歌词时显示当前句，前奏、空行或没有歌词时显示 [fallback]。
///
/// 歌词与播放页共用同一个读取入口（带缓存）；行号时钟只在播放且可见时走表，
/// 换行时只重建这一行文字。
class MiniLyricLine extends StatefulWidget {
  const MiniLyricLine({
    super.key,
    required this.track,
    required this.load,
    required this.fallback,
    required this.style,
  });

  final Track track;
  final Future<List<LyricLine>> Function(Track) load;
  final String fallback;
  final TextStyle style;

  @override
  State<MiniLyricLine> createState() => _MiniLyricLineState();
}

class _MiniLyricLineState extends State<MiniLyricLine> {
  LyricsClock? _clock;
  Object? _key;
  int _request = 0;

  /// 正在播放且播放条可见，此时才走表。
  bool _live = false;
  Duration _delay = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = widget.track;
    _delay = Duration(
      milliseconds: player.onBluetoothOutput
          ? (settings.bluetoothLyricsDelayMs * player.speed).round()
          : 0,
    );
    final key = settings.flag('miniLyrics')
        ? (
            track.id,
            track.title,
            track.artist,
            player.nativeState.sourceMetadataReady,
            settings.text('lyricsPriority'),
            settings.flag('onlineLyrics'),
            player.lyricsRevision,
          )
        : null;
    if (key != _key) {
      _key = key;
      _load(player);
    }
    // 暂停、跳转后按当前位置校准一次。
    _clock?.delay = _delay;
    _clock?.sync();
    _live = player.playing && TickerMode.valuesOf(context).enabled;
    _clock?.active = _live;
  }

  void _load(PlayerController player) {
    final request = ++_request;
    _use(null);
    if (_key == null) return;
    widget.load(widget.track).then((lines) {
      if (!mounted || request != _request || lines.isEmpty) return;
      setState(() {
        _use(
          LyricsClock(
            lines: lines,
            position: () => player.position,
            delay: _delay,
          ),
        );
        _clock!.active = _live;
      });
    }, onError: (Object _) {});
  }

  void _use(LyricsClock? clock) {
    _clock?.dispose();
    _clock = clock;
  }

  @override
  void dispose() {
    _request++;
    _clock?.dispose();
    super.dispose();
  }

  /// 当前句；还没唱到第一句或这一句没有文字时返回 null。
  LyricLine? _lineAt(LyricsClock clock, int index) {
    if (index < 0 || index >= clock.lines.length) return null;
    final line = clock.lines[index];
    if (!clock.activeRows.value.contains(index)) return null;
    return line.text.trim().isEmpty ? null : line;
  }

  Widget _lyrics(
    LyricsClock clock,
    int index,
    LyricLine line,
    SettingsController settings,
  ) {
    final text = line.text.trim();
    final translation = settings.flag('miniTranslation')
        ? line
              .translationFor(settings.text('lyricsTranslationLanguage'))
              ?.trim()
        : null;
    final motion =
        !Motion.reduced(context) && !MotionPreference.calmOf(context);
    final end = clock.endOf(index);
    final highlight =
        motion &&
        settings.flag('wordHighlight') &&
        (line.hasWords ||
            (settings.flag('estimateWordTiming') &&
                end != null &&
                end > line.at));
    Widget row(String value, {bool secondary = false}) => MiniLyricScroll(
      text: value,
      style: widget.style.copyWith(
        height: 1.16,
        fontSize: secondary ? 11 : widget.style.fontSize,
      ),
      clock: clock,
      index: index,
      scroll: motion && settings.flag('scrollMiniLyrics'),
      playing: _live && clock.running.value,
      speed: PlayerScope.read(context).speed,
      effect: !secondary && highlight
          ? WordEffect.parse(settings.text(WordEffect.key))
          : null,
      hue: widget.track.cover.hue,
    );
    if (translation == null || translation.isEmpty || translation == text) {
      return row(text);
    }
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.16,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row(text),
          const SizedBox(height: 1),
          row(translation, secondary: true),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    final settings = SettingsScope.of(context);
    if (clock == null) return _text(widget.fallback);
    // 第一句开唱前后行号都是 0，要靠 activeRows 发现开唱。
    return ListenableBuilder(
      listenable: Listenable.merge([clock, clock.activeRows, clock.running]),
      builder: (context, _) {
        final index = clock.value;
        final line = _lineAt(clock, index);
        final current = ValueKey(line == null ? -1 : index);
        return ClipRect(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 360)),
            reverseDuration: Motion.of(
              context,
              const Duration(milliseconds: 220),
            ),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (cur, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, ?cur],
            ),
            // 新句从下方升起，旧句向上淡出。
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: anim.drive(
                  Tween(
                    begin: Offset(0, child.key == current ? .6 : -.6),
                    end: Offset.zero,
                  ),
                ),
                child: child,
              ),
            ),
            child: KeyedSubtree(
              key: current,
              child: line == null
                  ? _text(widget.fallback)
                  : _lyrics(clock, index, line, settings),
            ),
          ),
        );
      },
    );
  }

  Widget _text(String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: widget.style,
  );
}
