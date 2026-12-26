import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/word_effect.dart';
import '../settings/settings_controller.dart';
import 'lyrics_source.dart';
import 'player_controller.dart';
import 'mini_lyric_scroll.dart';

/// 间奏保留上一句，前奏、尾奏或没有同步歌词时显示 [fallback]。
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
    this.layout,
  });

  final Track track;
  final Future<List<LyricLine>> Function(Track) load;
  final String fallback;
  final TextStyle style;

  /// 手机将歌词放在曲名上方，其他布局可只取歌词这一行。
  final Widget Function(Widget? lyric)? layout;

  @override
  State<MiniLyricLine> createState() => _MiniLyricLineState();
}

class _MiniLyricLineState extends State<MiniLyricLine> {
  LyricsClock? _clock;
  (PlayerController, LyricsSource)? _key;
  int _request = 0;

  /// 正在播放且播放条可见，此时才走表。
  bool _live = false;
  Duration _delay = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(MiniLyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 平板播放栏会复用这一行，切换输入并不一定触发依赖更新。
    if (!identical(oldWidget.track, widget.track)) _sync();
  }

  void _sync() {
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = widget.track;
    _delay = Duration(
      milliseconds: player.onBluetoothOutput
          ? (settings.bluetoothLyricsDelayMs * player.speed).round()
          : 0,
    );
    final key = settings.flag('miniLyrics')
        ? (player, lyricsSource(track, player, settings))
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

  /// 按播放位置查找，拖动到间奏也能正确显示，不能沿用跳转前的缓存。
  int? _lineAt(LyricsClock clock) {
    final index = clock.value;
    final lines = clock.lines;
    final line = lines[index];
    if (line.at.isNegative || clock.now < line.at) return null;
    if (clock.activeRows.value.contains(index) && line.text.trim().isNotEmpty) {
      return index;
    }
    if (!lines
        .skip(index + 1)
        .any((l) => !l.background && l.text.trim().isNotEmpty)) {
      return null;
    }
    for (var i = index; i >= 0; i--) {
      if (!lines[i].background && lines[i].text.trim().isNotEmpty) return i;
    }
    return null;
  }

  Widget _lyrics(
    LyricsClock clock,
    int index,
    LyricLine line,
    SettingsController settings,
  ) {
    final text = line.text.trim();
    final translation = settings.flag('miniTranslation')
        ? line.secondaryCaption(settings.text('lyricsTranslationLanguage'))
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
      playing:
          _live &&
          clock.running.value &&
          clock.activeRows.value.contains(index),
      speed: PlayerScope.read(context).speed,
      effect: !secondary && highlight
          ? WordEffect.parse(settings.text(WordEffect.key))
          : null,
      hue: widget.track.cover.hue,
    );
    if (translation == null) return row(text);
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
    Widget fallback() => widget.layout?.call(null) ?? _text(widget.fallback);
    if (clock == null) return fallback();
    // 第一句开唱前后行号都是 0，要靠 activeRows 发现开唱。
    return ListenableBuilder(
      listenable: Listenable.merge([clock, clock.activeRows, clock.running]),
      builder: (context, _) {
        final index = _lineAt(clock);
        if (index == null) return fallback();
        final current = ValueKey(index);
        final lyric = ClipRect(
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
              child: _lyrics(clock, index, clock.lines[index], settings),
            ),
          ),
        );
        return widget.layout?.call(lyric) ?? lyric;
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
