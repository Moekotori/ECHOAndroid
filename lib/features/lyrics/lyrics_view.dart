import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';
import '../../design/motion_transform.dart';
import '../../design/visual_ticks.dart';
import 'lyric_line.dart';
import 'lyric_text.dart';
import 'lyrics_clock.dart';
import 'lyrics_font.dart';
import 'lyrics_style.dart';
import 'lyrics_surface.dart';
import 'word_effect.dart';
import '../../l10n/localization.dart';

/// 播放页第二页：滚动歌词。排版和每行外观交给 [style]，颜色来自背景给的 [surface]；
/// 背景本身由播放页铺在整页后面，这里不画。
///
/// 换行时列表整体滚动，当前行之后的几行依次晚一点到位（错峰），像被前一行带着走。
/// 只在 [clock] 换行时滚动和重建。当前行有逐字时间且时钟在走时，逐帧更新
/// [LyricLineState.sweep]，只重绘那一行。歌词随曲目更换时由调用方换 key 重建。
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    required this.lines,
    required this.clock,
    required this.style,
    required this.surface,
    required this.fontSize,
    this.wordHighlight = true,
    this.centered = false,
    this.estimateWordTiming = false,
    this.highlightRomanization = true,
    this.wordEffect = WordEffect.flow,
    this.showTranslation = false,
    this.translationLanguage = '',
    this.showPronunciation = false,
    required this.onSeek,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final LyricsStyle style;
  final LyricsSurface surface;
  final double fontSize;
  final bool showTranslation, showPronunciation;
  final bool centered;
  final String translationLanguage;

  /// 「设置 → 歌词 → 逐字高亮」。关闭时当前行整行点亮，不逐帧刷新。
  final bool wordHighlight, estimateWordTiming, highlightRomanization;

  /// 「设置 → 歌词 → 逐字效果」。
  final WordEffect wordEffect;
  final ValueChanged<Duration> onSeek;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView>
    with TickerProviderStateMixin, VisualSmoothTicks {
  /// 两段列表从当前歌词向前和向后铺开，无需先测量前面的行。
  final _scroll = ScrollController(keepScrollOffset: false);
  static const _centerSliver = ValueKey('current-lyric-side');
  final _rowKeys = <int, GlobalKey>{};
  final _rowExtents = <int, double>{};
  late int _center;
  Object _viewportIdentity = Object();
  double Function(int)? _extentFor;
  TextPainter? _rowPainter;

  /// 滚动时长，与错峰共用。
  static const _scrollTime = Duration(milliseconds: 620);

  /// 错峰：每隔一行晚到的时间，以及最多错开几行。
  static const _lagStep = Duration(milliseconds: 45);
  static const _lagRows = 6;

  /// 错峰进度，0 到 1 覆盖滚动时长加上最远一行的延迟。
  late final _lag = AnimationController(
    vsync: this,
    duration: _scrollTime + _lagStep * _lagRows,
    value: 1,
  );

  /// 上次滚到的行，以及这次跳了几行（往回跳为负）；跳得远时不错峰。
  int _shown = 0;
  int _jump = 0;

  /// 当前行已唱字符数，见 [LyricLine.sungChars]。
  final _sung = <int, ValueNotifier<double>>{};
  final _pronounced = <int, ValueNotifier<double>>{};
  final _pronunciationOffsets = <int, List<double>?>{};
  final _readings = <int, String?>{};
  bool _allowEstimates = false;
  Duration? _idleAt, _nextWord;

  @override
  void onSmoothTick() {
    if (!_measure()) smoothTickActive = false;
  }

  void _onSample() {
    final idle = _idleAt;
    final next = _nextWord;
    final sample = widget.clock.sampledPosition.value;
    if (_visible &&
        (!widget.clock.running.value ||
            (idle != null &&
                (sample < idle || next != null && sample >= next)))) {
      _syncTicker();
    }
  }

  void _wakeAt(Duration? next) {
    if (next != null && (_nextWord == null || next < _nextWord!)) {
      _nextWord = next;
    }
  }

  /// 手指翻看歌词时暂停跟随，松手停稳后再等 [_browseHold] 回到当前行。
  bool _browsing = false;
  Timer? _resume;
  static const _browseHold = Duration(seconds: 3);

  /// 封面也使用行时钟。离屏播放期间合并换行，列表再次露出时直接从新行布局。
  bool _visible = true;

  Object? _layoutKey;

  TextStyle get _alternateStyle => lyricsFontStyle(
    context,
    widget.style
        .alternateTextStyle(widget.fontSize)
        .copyWith(color: widget.surface.dim),
  );

  /// 翻译、注音与上一行之间留一点空，折行的原文不贴着译文。
  double get _alternateGap => (_alternateStyle.fontSize ?? 12) * .3;

  List<String> _alternates(LyricLine line) => line.companions(
    showPronunciation: widget.showPronunciation,
    showTranslation: widget.showTranslation,
    language: widget.translationLanguage,
  );

  Widget _withAlternates(
    LyricLine line,
    Widget primary, {
    LyricLineState? state,
  }) {
    final text = _alternates(line);
    if (text.isEmpty) return primary;
    Widget alternates = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, alternate) in text.indexed)
          Padding(
            padding: EdgeInsets.only(top: _alternateGap),
            child:
                index == 0 &&
                    widget.highlightRomanization &&
                    state != null &&
                    state.highlighted == true &&
                    widget.wordHighlight &&
                    _canPronounce(state.index) &&
                    _pronounced.containsKey(state.index)
                ? DefaultTextStyle.merge(
                    textAlign: widget.centered
                        ? TextAlign.center
                        : widget.style.alternateAlign,
                    style: _alternateStyle.copyWith(color: widget.surface.ink),
                    child: LyricText(
                      LyricLineState(
                        text: alternate,
                        centered: widget.centered,
                        index: state.index,
                        offset: state.offset,
                        fontSize: _alternateStyle.fontSize ?? 12,
                        surface: widget.surface,
                        sweep: _pronounced[state.index],
                        effect: state.effect,
                      ),
                      restOpacity: .24,
                    ),
                  )
                : Text(
                    alternate,
                    textAlign: widget.centered
                        ? TextAlign.center
                        : widget.style.alternateAlign,
                    style: _alternateStyle,
                  ),
          ),
      ],
    );
    if (state != null) {
      alternates = widget.style.buildAlternates(context, state, alternates);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (state != null) Flexible(child: primary) else primary,
        alternates,
      ],
    );
  }

  double _fontSize(LyricLine line) =>
      line.background ? widget.fontSize * .78 : widget.fontSize;

  void _prepareRowLayout(BuildContext context, double width) {
    final base = DefaultTextStyle.of(context);
    final layout = lyricTextLayout(context);
    final key = (width, base.style, layout, _alternateStyle);
    if (_layoutKey == key) return;
    _layoutKey = key;
    _rowExtents.clear();
    _rowPainter?.dispose();
    final style = widget.style;
    final painter = TextPainter(
      textScaler: layout.scaler,
      textDirection: layout.direction,
      locale: layout.locale,
      textHeightBehavior: layout.heightBehavior,
    );
    _rowPainter = painter;
    double height(String text, TextStyle style, double width) {
      painter
        ..text = TextSpan(
          text: text,
          style: base.style.merge(style).merge(layout.overrides),
        )
        ..layout(maxWidth: math.max(0, width));
      return painter.height;
    }

    final minimum = style.rowExtent(widget.fontSize);
    final caption = style.lineCaptionStyle;
    final decoration =
        style.lineVerticalInset +
        (caption == null ? 0.0 : height('00:00', caption, double.infinity));
    _extentFor = (index) => _rowExtents.putIfAbsent(index, () {
      final line = widget.lines[index];
      final fontSize = _fontSize(line);
      final idle = lyricsFontStyle(
        context,
        style.lineTextStyle(fontSize, current: false),
      );
      final active = lyricsFontStyle(
        context,
        style.lineTextStyle(fontSize, current: true),
      );
      final idleWidth =
          width - style.lineHorizontalInset(fontSize, current: false);
      final activeWidth =
          width - style.lineHorizontalInset(fontSize, current: true);
      final idleHeight = height(line.text, idle, idleWidth);
      final activeHeight = idle == active && idleWidth == activeWidth
          ? idleHeight
          : height(line.text, active, activeWidth);
      var alternateHeight = 0.0;
      for (final text in _alternates(line)) {
        alternateHeight += _alternateGap + height(text, _alternateStyle, width);
      }
      final primaryHeight = math.max(idleHeight, activeHeight) + decoration;
      return (math.max(minimum, primaryHeight) + alternateHeight)
          .ceilToDouble();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_browsing) _follow(jump: true);
    });
  }

  void _fontsChanged() => setState(() => _layoutKey = null);

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _resume?.cancel();
      if (!_browsing) setState(() => _browsing = true);
      // A previously hidden word can move back into view during this drag.
      if (!smoothTickActive) _syncTicker();
    } else if (n is ScrollEndNotification && _browsing) {
      _resume?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _browsing) _syncTicker();
      });
      _resume = Timer(_browseHold, () {
        if (!mounted) return;
        setState(() => _browsing = false);
        _syncTicker();
        _follow();
      });
    }
    return false;
  }

  /// 点一句跳过去：结束翻看，下一次换句直接跟上。
  void _seekTo(int i) {
    _resume?.cancel();
    if (_browsing) {
      setState(() => _browsing = false);
      _syncTicker();
    }
    widget.onSeek(widget.lines[i].at);
  }

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onLine);
    widget.clock.activeRows.addListener(_onActiveRows);
    widget.clock.sampledPosition.addListener(_onSample);
    widget.clock.running.addListener(_onRunning);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
    _shown = widget.clock.value;
    _center = _shown;
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (!visible && _visible) {
      _resume?.cancel();
      if (_browsing) _resetCenter(widget.clock.value);
      _browsing = false;
    }
    if (visible && !_visible && _shown != widget.clock.value) {
      _resetCenter(widget.clock.value);
    }
    _visible = visible;
    _allowEstimates =
        !Motion.reduced(context) && !MotionPreference.calmOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.lines != widget.lines || old.clock != widget.clock) {
      _pronunciationOffsets.clear();
    }
    if (old.lines != widget.lines ||
        old.showTranslation != widget.showTranslation ||
        old.showPronunciation != widget.showPronunciation ||
        old.translationLanguage != widget.translationLanguage) {
      _readings.clear();
    }
    if (old.clock != widget.clock) {
      old.clock.removeListener(_onLine);
      old.clock.activeRows.removeListener(_onActiveRows);
      old.clock.sampledPosition.removeListener(_onSample);
      old.clock.running.removeListener(_onRunning);
      widget.clock.addListener(_onLine);
      widget.clock.activeRows.addListener(_onActiveRows);
      widget.clock.sampledPosition.addListener(_onSample);
      widget.clock.running.addListener(_onRunning);
      _resetCenter(widget.clock.value);
      _resume?.cancel();
      _browsing = false;
      _layoutKey = null;
    }
    _syncTicker();
    // 换样式、字号或辅助文字时重新测量。
    if (old.style != widget.style ||
        old.fontSize != widget.fontSize ||
        old.lines != widget.lines ||
        old.showTranslation != widget.showTranslation ||
        old.showPronunciation != widget.showPronunciation ||
        old.translationLanguage != widget.translationLanguage) {
      _layoutKey = null;
    }
  }

  void _onRunning() {
    // 定时器可能比暂停通知先读到 seek 后的位置，停表时补齐暂缓的换行。
    if (!_visible &&
        !widget.clock.running.value &&
        _shown != widget.clock.value) {
      setState(() => _resetCenter(widget.clock.value));
    }
    _syncTicker();
  }

  void _onLine() {
    if (!_visible) {
      if (!widget.clock.running.value) {
        setState(() => _resetCenter(widget.clock.value));
      }
      return;
    }
    _syncTicker();
    final jump = widget.clock.value - _shown;
    _shown = widget.clock.value;
    setState(() {
      _jump = jump.abs() <= 3 && !Motion.reduced(context) && !_browsing
          ? jump
          : 0;
    });
    if (_jump != 0) {
      _lag.duration = Motion.of(context, _scrollTime + _lagStep * _lagRows);
      _lag.forward(from: 0);
    } else {
      _lag.stop();
    }
    if (!_browsing) _follow();
  }

  /// 距当前行 [d] 行（顺着滚动方向往后数）的错峰位移：列表已滚到的进度减去
  /// 这一行晚出发后的进度，差多少就往回补多少。
  static double _lagOffset(double progress, int d, double distance) {
    if (progress == 0 || progress == 1) return 0;
    final run = _scrollTime.inMicroseconds;
    final step = _lagStep.inMicroseconds;
    final t = progress * (run + step * _lagRows);
    double at(double start) =>
        Motion.emphasized.transform(((t - start) / run).clamp(0.0, 1.0));
    return distance * (at(0) - at((step * d).toDouble()));
  }

  double _lagDistance(int current) {
    if (_jump == 0) return 0;
    final extentFor = _extentFor;
    if (extentFor == null) return 0;
    final previous = current - _jump;
    var distance = 0.0;
    for (
      var i = math.min(previous, current);
      i < math.max(previous, current);
      i++
    ) {
      distance += extentFor(i);
    }
    return distance * _jump.sign;
  }

  void _onActiveRows() {
    if (!_visible) return;
    _trimSweeps();
    _syncTicker();
    setState(() {});
  }

  // Retain the active voices and mounted rows, not every notifier ever
  // allocated while listening or seeking through a long recording.
  void _trimSweeps() {
    if (_sung.length < 32 && _pronounced.length < 32 && _readings.length < 64) {
      return;
    }
    final active = widget.clock.activeRows.value;
    bool expired(int index) =>
        !active.contains(index) && _rowKeys[index]?.currentContext == null;
    bool release(int index, ValueNotifier<double> sweep) {
      if (!expired(index)) return false;
      sweep.dispose();
      return true;
    }

    _sung.removeWhere(release);
    _pronounced.removeWhere(release);
    _pronunciationOffsets.removeWhere((i, _) => expired(i));
    _readings.removeWhere((i, _) => expired(i));
  }

  bool _canSweep(int i) {
    final line = widget.lines[i];
    if (line.hasWords) return true;
    if (!_allowEstimates ||
        !widget.estimateWordTiming ||
        line.at.isNegative ||
        line.text.isEmpty) {
      return false;
    }
    final end = widget.clock.endOf(i);
    return end != null && end > line.at;
  }

  String? _reading(int i) => _readings.putIfAbsent(i, () {
    final line = widget.lines[i];
    if (!widget.showTranslation && !widget.showPronunciation) return null;
    final reading = line.displayReading;
    if (widget.showPronunciation || reading == null) return reading;
    final translation = line.translationFor(widget.translationLanguage);
    if (translation?.trim() == reading.trim()) return translation;
    return null;
  });

  bool _canPronounce(int i) {
    if (!widget.highlightRomanization) return false;
    final line = widget.lines[i];
    if (_reading(i)?.trim().isNotEmpty != true || line.text.isEmpty) {
      return false;
    }
    if (line.hasWords || line.romanizationWords.isNotEmpty) return true;
    final end = widget.clock.endOf(i);
    // With no word timestamps the pronunciation switch controls its own
    // estimate. Do not force an estimate onto the original or translation.
    return _allowEstimates &&
        !line.at.isNegative &&
        end != null &&
        end > line.at;
  }

  /// Only visible, active lines share the playback clock. Estimated timing is display-only.
  void _syncTicker() {
    smoothTickActive =
        _measure() && widget.clock.running.value && _sweepInView();
  }

  // Only check geometry when synchronizing, never on each animation frame.
  // A cached row can still be mounted beyond the viewport.
  bool _sweepInView() {
    if (!_browsing ||
        !_scroll.hasClients ||
        _scroll.position.isScrollingNotifier.value) {
      return true;
    }
    for (final i in widget.clock.activeRows.value) {
      final row = _rowKeys[i]?.currentContext?.findRenderObject();
      if (row is! RenderBox || !row.attached || !row.hasSize) continue;
      final viewport = RenderAbstractViewport.of(row);
      final origin = row.localToGlobal(Offset.zero, ancestor: viewport);
      if (viewport.paintBounds.overlaps(origin & row.size)) return true;
    }
    return false;
  }

  bool _measure() {
    _idleAt = _nextWord = null;
    if (!widget.wordHighlight || !_visible) return false;
    final clock = widget.clock;
    final now = clock.now;
    var pending = false;
    for (final i in clock.activeRows.value) {
      final pronounce = _canPronounce(i);
      final sweep = _canSweep(i);
      if (!sweep && !pronounce) continue;
      final line = widget.lines[i];
      final end = clock.endOf(i);
      final value = _sung.putIfAbsent(i, () => ValueNotifier(0.0));
      if (line.hasWords) {
        final position = line.wordProgress(now, lineEnd: end);
        value.value = position.chars;
        _wakeAt(position.resumeAt);
        if (position.moving) pending = true;
      } else if (sweep || line.romanizationWords.isEmpty) {
        value.value = end == null || end <= line.at
            ? 0.0
            : line.text.length *
                  ((now - line.at).inMicroseconds /
                          (end - line.at).inMicroseconds)
                      .clamp(0.0, 1.0);
        if (value.value < line.text.length) pending = true;
      }
      if (pronounce) {
        final text = _reading(i);
        if (text == null || text.isEmpty) continue;
        final progress = _pronounced.putIfAbsent(i, () => ValueNotifier(0.0));
        if (line.romanizationWords.isNotEmpty) {
          final reading = line.wordProgress(
            now,
            lineEnd: end,
            pronunciation: true,
          );
          progress.value = reading.chars;
          _wakeAt(reading.resumeAt);
          if (reading.moving) pending = true;
          continue;
        }
        final offsets = _pronunciationOffsets.putIfAbsent(
          i,
          line.pronunciationOffsets,
        );
        progress.value = line.readingProgress(
          value.value,
          text.length,
          offsets,
        );
      }
    }
    if (!pending && clock.activeRows.value.isNotEmpty) _idleAt = now;
    return pending;
  }

  void _follow({bool jump = false}) {
    if (!mounted || !_scroll.hasClients || !_scroll.position.haveDimensions) {
      return;
    }
    final index = widget.clock.value;
    final row = _rowKeys[index]?.currentContext?.findRenderObject();
    if (row == null || !row.attached) {
      setState(() => _resetCenter(index));
      return;
    }
    final position = _scroll.position;
    final target = RenderAbstractViewport.of(row)
        .getOffsetToReveal(row, 0)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((position.pixels - target).abs() < .01) return;
    final duration = jump ? Duration.zero : Motion.of(context, _scrollTime);
    if (duration == Duration.zero) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(target, duration: duration, curve: Motion.emphasized);
    }
  }

  void _resetCenter(int index) {
    _lag.stop();
    _shown = index;
    _center = index;
    _jump = 0;
    _viewportIdentity = Object();
    _rowKeys.clear();
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onLine);
    widget.clock.activeRows.removeListener(_onActiveRows);
    widget.clock.sampledPosition.removeListener(_onSample);
    widget.clock.running.removeListener(_onRunning);
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _resume?.cancel();
    _lag.dispose();
    for (final sweep in _sung.values.followedBy(_pronounced.values)) {
      sweep.dispose();
    }
    _scroll.dispose();
    _rowPainter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final padding = widget.centered
        ? style.padding.copyWith(
            left: style.padding.horizontal / 2,
            right: style.padding.horizontal / 2,
          )
        : style.padding;
    if (widget.lines.isEmpty) {
      return Center(
        child: Text(
          context.l10n.noLyricsForTrack,
          style: TextStyle(
            fontSize: 15,
            color: widget.surface.dim.withValues(alpha: .45),
          ),
        ),
      );
    }
    if (widget.lines.first.at.isNegative) {
      return ListView.builder(
        padding: padding,
        itemCount: widget.lines.length,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: _withAlternates(
            widget.lines[index],
            Text(
              widget.lines[index].text,
              textAlign: widget.centered ? TextAlign.center : null,
              style: lyricsFontStyle(
                context,
                TextStyle(
                  color: widget.surface.dim,
                  fontSize: widget.fontSize,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final current = widget.clock.value;
    final active = widget.clock.activeRows.value;
    final row = style.rowExtent(widget.fontSize);
    // 行高准备好后整次换行只求一次距离。出入错峰范围时保留同一棵行子树。
    late final distance = _lagDistance(current);
    Widget buildRow(BuildContext context, int i) {
      if (_rowKeys.length >= 128 && !_rowKeys.containsKey(i)) {
        _rowKeys.removeWhere((_, key) => key.currentContext == null);
      }
      if (_rowExtents.length >= 512 && !_rowExtents.containsKey(i)) {
        _rowExtents.removeWhere((index, _) => !_rowKeys.containsKey(index));
      }
      final line = widget.lines[i];
      final d = (i - current) * _jump.sign;
      final lagged = d >= 1 && d <= _lagRows && distance != 0;
      final state = LyricLineState(
        text: line.text,
        centered: widget.centered,
        start: line.at,
        index: i,
        offset: i - current,
        fontSize: _fontSize(line),
        surface: widget.surface,
        highlighted: active.contains(i),
        browsing: _browsing,
        sweep: widget.wordHighlight && active.contains(i) && _canSweep(i)
            ? _sung[i]
            : null,
        effect: widget.wordEffect,
        holds: active.contains(i) ? line.heldChars() : const {},
      );
      return SizedBox(
        key: _rowKeys.putIfAbsent(i, GlobalKey.new),
        height: _extentFor!(i),
        child: MotionTransform.slideY(
          progress: lagged ? _lag : kAlwaysDismissedAnimation,
          map: lagged ? (t) => _lagOffset(t, d, distance) : null,
          child: Semantics(
            onTapHint: context.l10n.seekToLyric,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _seekTo(i),
              child: style.wrapRow(
                context,
                state,
                _withAlternates(
                  line,
                  style.buildLine(context, state),
                  state: state,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        _prepareRowLayout(
          context,
          math.max(0, box.maxWidth - style.padding.horizontal),
        );
        final top = (box.maxHeight * style.anchor - row / 2).clamp(
          0.0,
          box.maxHeight,
        );
        final center = _center;
        final list = CustomScrollView(
          key: ObjectKey(_viewportIdentity),
          controller: _scroll,
          center: _centerSliver,
          anchor: box.maxHeight > 0 ? top / box.maxHeight : 0,
          semanticChildCount: widget.lines.length,
          slivers: [
            if (center > 0)
              SliverPadding(
                padding: padding.copyWith(top: top, bottom: 0),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => buildRow(context, center - 1 - i),
                    childCount: center,
                    semanticIndexCallback: (_, i) => center - 1 - i,
                  ),
                ),
              ),
            SliverPadding(
              key: _centerSliver,
              padding: padding.copyWith(top: 0, bottom: box.maxHeight - top),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => buildRow(context, center + i),
                  childCount: widget.lines.length - center,
                  semanticIndexOffset: center,
                ),
              ),
            ),
          ],
        );
        final watched = NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: list,
        );
        final fade = style.edgeFade;
        if (fade == null) return watched;
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: fade.createShader,
          child: watched,
        );
      },
    );
  }
}
