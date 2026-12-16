import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/cover_crossfade.dart';
import '../../../design/motion.dart';
import '../../../l10n/localization.dart';
import '../lyrics_clock.dart';
import 'groove_paint.dart';
import 'groove_timeline.dart';

/// The record is the lyric viewport. Compact, plain-text and accessible
/// layouts can use the standard lyric list.
class GrooveLyricsStage extends StatelessWidget {
  const GrooveLyricsStage({
    super.key,
    required this.cover,
    required this.clock,
    required this.wordHighlight,
    required this.duration,
    required this.showTranslation,
    required this.showPronunciation,
    required this.translationLanguage,
    required this.onSeek,
    required this.child,
    this.playing = false,
    this.loading = false,
  });

  final CoverArt cover;
  final LyricsClock clock;
  final bool wordHighlight;
  final bool showTranslation, showPronunciation;
  final String translationLanguage;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Widget child;
  final bool playing;

  /// Lyrics for a new song are on their way: keep the record on screen with
  /// the arm raised instead of falling back to the list.
  final bool loading;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const captionsHeight = 64.0;
      final side = math.min(
        bounds.maxWidth - 24,
        bounds.maxHeight - captionsHeight,
      );
      if (side < 112 ||
          clock.lines.isEmpty && !loading ||
          clock.lines.firstOrNull?.at.isNegative == true ||
          MediaQuery.accessibleNavigationOf(context) ||
          MediaQuery.textScalerOf(context).scale(16) > 23) {
        return child;
      }
      final disc = GrooveRecord(
        cover: cover,
        clock: clock,
        duration: duration,
        wordHighlight: wordHighlight,
        playing: playing,
      );
      return ValueListenableBuilder(
        valueListenable: clock,
        child: disc,
        builder: (context, active, disc) {
          final line = clock.lines.elementAtOrNull(active);
          final translation = showTranslation
              ? line?.translationFor(translationLanguage)
              : null;
          final pronunciation = showPronunciation ? line?.pronunciation : null;
          final caption = [
            ?pronunciation,
            ?translation,
          ].where((value) => value.trim().isNotEmpty).join('\n');
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Same tree with or without a line, so the record keeps its
              // state while the next song's lyrics load.
              Semantics(
                label: line?.text,
                onTapHint: line == null ? null : context.l10n.seekToLyric,
                onTap: line == null ? null : () => onSeek(line.at),
                child: GestureDetector(
                  excludeFromSemantics: true,
                  onTap: line == null ? null : () => onSeek(line.at),
                  child: SizedBox.square(dimension: side, child: disc),
                ),
              ),
              SizedBox(
                height: captionsHeight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.medium),
                    switchInCurve: Motion.emphasized,
                    switchOutCurve: Motion.exit,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.topCenter,
                      children: [...previous, ?current],
                    ),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, .18),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Text(
                      caption,
                      key: ValueKey(caption),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFA8B0C8),
                        fontFamily: 'serif',
                        fontSize: 15,
                        height: 1.46,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

/// A record whose groove carries the lyrics. With a [clock] it is turned by
/// playback itself: it stops when the song pauses and follows seeks. Without
/// one it shows [current] around the groove, spinning while [playing], or the
/// fixed lines of the style preview when [advance] is given.
class GrooveRecord extends StatefulWidget {
  const GrooveRecord({
    super.key,
    required this.cover,
    this.current = '',
    this.previous = '',
    this.next = '',
    this.playing = false,
    this.advance,
    this.sung,
    this.clock,
    this.duration = Duration.zero,
    this.wordHighlight = false,
  });

  final CoverArt cover;
  final String previous, current, next;
  final bool playing;
  final double Function()? advance, sung;
  final LyricsClock? clock;
  final Duration duration;
  final bool wordHighlight;

  @override
  State<GrooveRecord> createState() => _GrooveRecordState();
}

class _GrooveRecordState extends State<GrooveRecord>
    with TickerProviderStateMixin {
  /// Groove position under the stylus. The label and every glyph turn by
  /// `spin / GrooveSpiral.needle` radians.
  final _spin = ValueNotifier(0.0);
  final _glyphs = GrooveGlyphs();
  late final Ticker _ticker;
  late final AnimationController _lift;

  /// Brightens a newly sung line.
  late final AnimationController _fade;

  /// Lyrics change: old text fades, the arm rises, new text fades in.
  late final AnimationController _swap;
  late final Animation<double> _textOpacity;
  late final GrooveFocus _focus;
  late final GrooveArmPainter _arm;
  late GrooveTimeline _timeline;
  late GrooveTextPainter _text;

  /// The lyrics on screen. Lags [GrooveRecord.clock] while a swap fades out.
  LyricsClock? _shown;

  /// Time the outgoing lyrics stopped at during a swap.
  Duration? _frozen;

  Duration? _last;
  double _velocity = 0;
  double? _seekFrom;
  double _seekT = 0;
  bool _snap = true;

  /// Follow lag in seconds: longer right after play resumes, so the record
  /// visibly spins up, and a little longer when it is coasting to a stop.
  double _ease = .12;

  static const _metaSpeed = 18.0;
  static const _swapPoint = .42;

  bool get _down =>
      widget.advance != null ||
      widget.playing && widget.clock?.lines.isEmpty != true;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _lift = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
      value: _down ? 0 : 1,
    );
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 1,
    );
    _swap = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
      value: 1,
    )..addListener(_swapTick);
    _textOpacity = _swap.drive(
      TweenSequence([
        TweenSequenceItem(
          tween: Tween(
            begin: 1.0,
            end: 0.0,
          ).chain(CurveTween(curve: Motion.exit)),
          weight: _swapPoint,
        ),
        TweenSequenceItem(
          tween: Tween(
            begin: 0.0,
            end: 1.0,
          ).chain(CurveTween(curve: Motion.emphasized)),
          weight: 1 - _swapPoint,
        ),
      ]),
    );
    _focus = GrooveFocus(_fade);
    _arm = GrooveArmPainter(_lift, _swap);
    _shown = widget.clock;
    _listen(widget.clock);
    _layout();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _kick();
  }

  @override
  void didUpdateWidget(GrooveRecord oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduced = Motion.reduced(context);
    var relayout =
        oldWidget.duration != widget.duration ||
        oldWidget.wordHighlight != widget.wordHighlight ||
        oldWidget.current != widget.current ||
        oldWidget.previous != widget.previous ||
        oldWidget.next != widget.next ||
        oldWidget.advance != widget.advance ||
        oldWidget.sung != widget.sung;
    if (oldWidget.clock != widget.clock) {
      _unlisten(oldWidget.clock);
      _listen(widget.clock);
      final fadingOut = _swap.isAnimating && _frozen != null;
      if (fadingOut) {
        // The swap already in flight picks up the newest lyrics.
      } else if (reduced || _shown == null || widget.clock == null) {
        _shown = widget.clock;
        _snap = true;
        relayout = true;
      } else {
        _frozen = _stable ?? _shown!.now;
        _swap.forward(from: 0);
      }
    }
    if (relayout && _frozen == null) _layout();
    if (oldWidget.playing != widget.playing) {
      _ease = widget.playing ? .42 : .22;
    }
    final wasDown =
        oldWidget.advance != null ||
        oldWidget.playing && oldWidget.clock?.lines.isEmpty != true;
    if (wasDown != _down) {
      final to = _down ? 0.0 : 1.0;
      if (reduced) {
        _lift.value = to;
      } else {
        _lift.animateTo(to, curve: Curves.easeOutCubic);
      }
    }
    // Also catches a paused seek, which rebuilds the page.
    _kick();
  }

  void _listen(LyricsClock? clock) {
    clock?.addListener(_kick);
    clock?.running.addListener(_kick);
  }

  void _unlisten(LyricsClock? clock) {
    clock?.removeListener(_kick);
    clock?.running.removeListener(_kick);
  }

  /// Halfway through a swap, with the old lyrics faded out, lay out the new.
  void _swapTick() {
    if (_frozen == null || _swap.value < _swapPoint) return;
    setState(() {
      _frozen = null;
      _shown = widget.clock;
      _snap = true;
      _layout();
    });
    _kick();
  }

  /// The player switches songs a frame or so before the lyrics follow, and
  /// meanwhile the old clock already reads the new song's time. A swap freezes
  /// the old lyrics at the last reading that followed on from the one before.
  Duration? _lastRead, _stable;

  Duration _now() {
    if (_frozen case final frozen?) return frozen;
    final now = _shown!.now;
    final last = _lastRead;
    if (last != null &&
        (now - last).abs() < const Duration(milliseconds: 1500)) {
      _stable = now;
    }
    _lastRead = now;
    return now;
  }

  void _layout() {
    final clock = _shown;
    _lastRead = _stable = null;
    final advance = widget.advance;
    _timeline = clock != null
        ? GrooveTimeline.lyrics(clock, widget.duration, _glyphs.measure)
        : GrooveTimeline.still(
            advance == null
                ? const []
                : [widget.previous, widget.current, widget.next],
            _glyphs.measure,
          );
    if (clock == null && advance != null) {
      final run = _timeline.runs[1];
      _spin.value = run.offset + run.width * advance();
    }
    _focus
      ..current = clock == null ? 1 : _timeline.indexAt(clock.now)
      ..previous = -1;
    _fade.value = 1;
    _text = GrooveTextPainter(
      spin: _spin,
      glyphs: _glyphs,
      timeline: _timeline,
      focus: _focus,
      repaint: Listenable.merge([_spin, _fade]),
      now: clock == null ? null : _now,
      meta: clock == null && advance == null ? '${widget.current}  ·  ' : null,
      sung: widget.sung,
      wordHighlight: widget.wordHighlight,
    );
  }

  /// Moves the light to the line being sung.
  void _refocus() {
    final index = _timeline.indexAt(_now());
    if (index == _focus.current) return;
    _focus
      ..previous = _focus.current
      ..current = index;
    if (_snap || Motion.reduced(context)) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  void _kick() {
    if (!mounted) return;
    final clock = widget.clock;
    if (clock != null && _shown != null) {
      if (!clock.running.value) {
        _ticker.stop();
        _snap = true;
        return;
      }
      if (_snap) {
        // Opening the lyrics lands on the right spot without a spin-up.
        _refocus();
        _spin.value = _timeline.cursor(_now());
        _seekFrom = null;
        _snap = false;
      }
    } else if (widget.advance != null || !widget.playing && _velocity == 0) {
      _ticker.stop();
      return;
    }
    if (!_ticker.isActive) {
      _last = null;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = _last == null
        ? 1 / 60
        : ((elapsed - _last!).inMicroseconds / 1e6).clamp(0.0, .1);
    _last = elapsed;
    final reduced = Motion.reduced(context);
    if (_shown == null) {
      // The cover page has no lyrics to follow: spin up and coast down.
      final goal = widget.playing && !reduced ? _metaSpeed : 0.0;
      _velocity += (goal - _velocity) * (1 - math.exp(-dt / .4));
      if (goal == 0 && _velocity < .05) {
        _velocity = 0;
        _ticker.stop();
      }
      _spin.value += _velocity * dt;
      return;
    }
    _refocus();
    final target = _timeline.cursor(_now());
    var spin = _spin.value;
    if (reduced) {
      spin = target;
      _seekFrom = null;
    } else if (_seekFrom case final from?) {
      _seekT = math.min(1, _seekT + dt / .5);
      spin = from + (target - from) * Curves.easeInOutCubic.transform(_seekT);
      if (_seekT >= 1) _seekFrom = null;
    } else if ((target - spin).abs() > 96) {
      // A seek: wind the record over at most a turn and a quarter.
      const turns = 2 * math.pi * GrooveSpiral.needle * 1.25;
      _seekFrom = target - (target - spin).clamp(-turns, turns);
      _seekT = 0;
      spin = _seekFrom!;
    } else {
      spin += (target - spin) * (1 - math.exp(-dt / _ease));
      _ease = math.max(.12, _ease - dt * .45);
    }
    final settled =
        !widget.playing &&
        _seekFrom == null &&
        _frozen == null &&
        !_fade.isAnimating &&
        (target - spin).abs() < .02;
    if (settled) {
      spin = target;
      _ticker.stop();
    }
    _spin.value = spin;
  }

  @override
  void dispose() {
    _unlisten(widget.clock);
    _ticker.dispose();
    _lift.dispose();
    _fade.dispose();
    _swap.dispose();
    _spin.dispose();
    _glyphs.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const RepaintBoundary(
        child: CustomPaint(painter: GrooveDiscPainter(), isComplex: true),
      ),
      FadeTransition(
        opacity: _textOpacity,
        child: RepaintBoundary(child: CustomPaint(painter: _text)),
      ),
      Center(
        child: FractionallySizedBox(
          widthFactor: .305,
          heightFactor: .305,
          child: AnimatedBuilder(
            animation: _spin,
            builder: (context, label) => Transform.rotate(
              angle: -_spin.value / GrooveSpiral.needle,
              child: label,
            ),
            child: RepaintBoundary(
              child: ClipOval(
                child: CoverCrossfade(
                  cover: widget.cover,
                  duration: const Duration(milliseconds: 420),
                  builder: (_, cover) =>
                      CoverImage(cover, radius: 0, border: false),
                ),
              ),
            ),
          ),
        ),
      ),
      RepaintBoundary(child: CustomPaint(painter: _arm)),
    ],
  );
}
