import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../lyrics/formats/parsed_lyrics.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyric_text.dart';
import '../lyrics/lyrics_style.dart';
import '../lyrics/lyrics_surface.dart';

/// 编辑页里的歌词试播：本地时钟走表，当前行跟随滚动，逐字行用播放页同款 [LyricText]
/// 画扫光。点任一行跳到该行；离开预览（组件销毁）时时钟一并停掉。
class LyricsPreview extends StatefulWidget {
  const LyricsPreview({
    super.key,
    required this.lyrics,
    required this.hue,
    required this.duration,
  });

  final ParsedLyrics lyrics;

  /// 封面色相，用于逐字高亮。
  final double hue;

  /// 曲目时长；比最后一行还短时按最后一行再加几秒。
  final Duration duration;

  @override
  State<LyricsPreview> createState() => _LyricsPreviewState();
}

class _LyricsPreviewState extends State<LyricsPreview>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _scroll = ScrollController();
  final _sweep = ValueNotifier<double>(0);
  final _progress = ValueNotifier<Duration>(Duration.zero);
  final _keys = <int, GlobalKey>{};

  /// 开始走表时的位置；播放中位置 = 锚点 + 走过的时间。
  Duration _anchor = Duration.zero;
  Duration _position = Duration.zero;
  int _current = -1;

  /// 预览一次排好全部行，以便远距离跳转后也能对齐；极端长的文件只试播前面这些行，
  /// 原文照常完整编辑和保存。
  static const _maxLines = 1000;

  late List<LyricLine> _lines = _cap(widget.lyrics.lines);

  static List<LyricLine> _cap(List<LyricLine> l) =>
      l.length > _maxLines ? l.sublist(0, _maxLines) : l;

  Duration get _total {
    final last = _lines.isEmpty ? Duration.zero : _lines.last.at;
    final tail = last + const Duration(seconds: 6);
    return widget.duration > tail ? widget.duration : tail;
  }

  @override
  void didUpdateWidget(LyricsPreview old) {
    super.didUpdateWidget(old);
    if (identical(old.lyrics, widget.lyrics)) return;
    _lines = _cap(widget.lyrics.lines);
    // 换了歌词（导入或改原文）：保留播放状态和位置，超出新时长时回到开头。
    _keys.clear();
    _current = -1;
    final to = _position < _total ? _position : Duration.zero;
    _restart(to);
    _locate(to);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    _sweep.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final p = _anchor + elapsed;
    if (p >= _total) {
      _ticker.stop();
      _anchor = Duration.zero;
      _move(Duration.zero);
      setState(() {});
      return;
    }
    _move(p);
  }

  void _toggle() {
    EchoHaptics.selectionClick(context);
    setState(() {
      if (_ticker.isActive) {
        _ticker.stop();
      } else {
        // 停在结尾时从头放。
        _anchor = _position >= _total ? Duration.zero : _position;
        _ticker.start();
      }
    });
  }

  void _seek(Duration to) {
    final t = to < Duration.zero ? Duration.zero : (to > _total ? _total : to);
    _restart(t);
    _move(t);
    setState(() {});
  }

  /// 以 [from] 为锚点重新走表；暂停中只记锚点，保持暂停。
  void _restart(Duration from) {
    _anchor = from;
    if (_ticker.isActive) {
      _ticker
        ..stop()
        ..start();
    }
  }

  /// 推算当前行与逐字进度，换行时重建并让该行滚到视区上部。
  void _move(Duration p) {
    final i = _locate(p);
    if (i != _current) {
      setState(() => _current = i);
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow(i));
    }
  }

  /// 更新位置和扫光，返回当前行下标（还没到第一行为 -1）。行按时间排好，二分查找。
  int _locate(Duration p) {
    _position = p;
    var lo = 0, hi = _lines.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_lines[mid].at <= p) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final i = lo - 1;
    if (i >= 0 && _lines[i].hasWords) {
      _sweep.value = _lines[i].sungChars(
        p,
        lineEnd: i + 1 < _lines.length ? _lines[i + 1].at : null,
      );
    }
    _progress.value = p;
    return i;
  }

  /// 只滚动歌词框自己，不带动外层编辑页。
  void _follow(int i) {
    if (!mounted || !_scroll.hasClients) return;
    final box = _keys[i < 0 ? 0 : i]?.currentContext?.findRenderObject();
    if (box == null || !box.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final target = viewport
        .getOffsetToReveal(box, .38)
        .offset
        .clamp(
          _scroll.position.minScrollExtent,
          _scroll.position.maxScrollExtent,
        );
    if ((target - _scroll.offset).abs() < 1) return;
    _scroll.animateTo(
      target,
      duration: Motion.of(context, const Duration(milliseconds: 520)),
      curve: Motion.emphasized,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    if (!widget.lyrics.synced) return _Untimed(lines: _lines);
    final surface = LyricsSurface.fromColors(c, widget.hue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 300,
          child: ShaderMask(
            // 上下边缘淡出，行从雾里进出。只取遮罩透明度，不改文字颜色。
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x00000000),
                Color(0xFF000000),
                Color(0xFF000000),
                Color(0x00000000),
              ],
              stops: [0, .14, .86, 1],
            ).createShader(r),
            // 歌词框不接手拖动：手指放在歌词上照样滚动整页；定位靠点行和进度条。
            // 全部行一次排好，跳到很远的位置时目标行也已经有布局可以对齐。
            child: SingleChildScrollView(
              controller: _scroll,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _lines.length; i++)
                    _Line(
                      key: _keys.putIfAbsent(i, GlobalKey.new),
                      line: _lines[i],
                      index: i,
                      offset: _current < 0 ? i + 1 : i - _current,
                      surface: surface,
                      sweep: i == _current && _lines[i].hasWords
                          ? _sweep
                          : null,
                      onTap: () {
                        EchoHaptics.selectionClick(context);
                        _seek(_lines[i].at);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        _Transport(
          playing: _ticker.isActive,
          position: _progress,
          total: _total,
          onToggle: _toggle,
          onSeek: _seek,
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.line,
    required this.index,
    required this.offset,
    required this.surface,
    required this.sweep,
    required this.onTap,
  });

  final LyricLine line;
  final int index, offset;
  final LyricsSurface surface;
  final ValueNotifier<double>? sweep;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final now = offset == 0;
    final opacity = now
        ? 1.0
        : switch (offset.abs()) {
            1 => .42,
            2 => .3,
            _ => .22,
          };
    final style = TextStyle(
      fontSize: 19,
      height: 1.35,
      fontWeight: FontWeight.w700,
      letterSpacing: -.2,
      color: c.fg,
    );
    final sub = [
      line.translation,
      line.romanization,
    ].whereType<String>().where((s) => s.trim().isNotEmpty);
    return Pressable(
      scale: .98,
      semanticLabel: line.text,
      onTap: onTap,
      child: AnimatedOpacity(
        opacity: opacity,
        duration: Motion.of(context, Motion.medium),
        curve: Motion.emphasized,
        child: AnimatedScale(
          scale: now ? 1 : .96,
          alignment: Alignment.centerLeft,
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 7, 18, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle(
                  style: style,
                  child: sweep == null
                      ? Text(line.text.isEmpty ? '···' : line.text)
                      : LyricText(
                          LyricLineState(
                            text: line.text,
                            index: index,
                            offset: 0,
                            fontSize: 19,
                            surface: surface,
                            sweep: sweep,
                          ),
                          restOpacity: .3,
                        ),
                ),
                for (final s in sub)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      s,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: c.fg2,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 播放键、进度条和时间。拖动或点按进度条跳转。
class _Transport extends StatelessWidget {
  const _Transport({
    required this.playing,
    required this.position,
    required this.total,
    required this.onToggle,
    required this.onSeek,
  });

  final bool playing;
  final ValueNotifier<Duration> position;
  final Duration total;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    String time(Duration d) =>
        '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    final mono = TextStyle(
      fontSize: 11.5,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 16, 12),
      child: Row(
        children: [
          Pressable(
            scale: .88,
            semanticLabel: playing ? l.tagLyricsPause : l.tagLyricsPlay,
            onTap: onToggle,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: c.fg, shape: BoxShape.circle),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 22,
                color: c.bg,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ValueListenableBuilder<Duration>(
              valueListenable: position,
              builder: (context, p, _) {
                final t = total.inMilliseconds == 0
                    ? 0.0
                    : (p.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
                return Row(
                  children: [
                    SizedBox(width: 34, child: Text(time(p), style: mono)),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          void at(double x) => onSeek(
                            total * (x / box.maxWidth).clamp(0.0, 1.0),
                          );
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) => at(d.localPosition.dx),
                            onHorizontalDragUpdate: (d) =>
                                at(d.localPosition.dx),
                            child: SizedBox(
                              height: 28,
                              child: Center(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: SizedBox(
                                    height: 3,
                                    child: Stack(
                                      children: [
                                        Container(color: c.hair),
                                        FractionallySizedBox(
                                          widthFactor: t,
                                          child: Container(color: c.fg),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    SizedBox(
                      width: 38,
                      child: Text(
                        time(total),
                        textAlign: TextAlign.end,
                        style: mono,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 纯文本：整段列出，并说明没有时间轴。
class _Untimed extends StatelessWidget {
  const _Untimed({required this.lines});
  final List<LyricLine> lines;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                l.text,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            context.l10n.tagLyricsUntimedNote,
            style: TextStyle(fontSize: 12.5, color: c.fg3),
          ),
        ],
      ),
    );
  }
}
