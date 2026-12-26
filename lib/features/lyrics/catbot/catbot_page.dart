import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'catbot_deck.dart';
import 'catbot_frame.dart';
import 'catbot_instruments.dart';
import 'catbot_orbit.dart';
import 'catbot_signal.dart';
import 'catbot_tone.dart';

/// 舞台上显示的曲目信息。缺的字段显示为淡色的「—」。
@immutable
class CatbotTrack {
  const CatbotTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.quality,
    this.codec,
    this.output,
  });

  final String id, title, artist, album;

  /// 例如 `24 bit / 96 kHz`。
  final String? quality;

  /// 例如 `FLAC`。
  final String? codec;

  /// 输出判定，例如 `Bit-Perfect`、`system mixer`。
  final String? output;
}

/// CatBot:3 · Audio Visualizer 的手机版：整页音频舞台，封面与歌词合在一页。
///
/// 移植自 PC 端 `lyrics_view/catbot.rs`。PC 是横向的三块面板（左圆环、右仪表、底部歌词台），
/// 手机竖排成：顶栏与读数、圆环面板（四角读数）、曲目与仪表面板（频谱、波形）、
/// 歌词台和一行播放键。页面只读传入的状态，操作经回调交回播放页。
class CatbotLyricsPage extends StatefulWidget {
  const CatbotLyricsPage({
    super.key,
    this.seekTarget,
    required this.track,
    required this.cover,
    required this.lines,
    required this.clock,
    required this.signal,
    required this.playing,
    required this.duration,
    required this.mode,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    required this.onClose,
    required this.onCycleMode,
    this.onChooseMode,
    required this.onOpenQueue,
    required this.onMore,
    this.tone,
    this.lyricsLoading = false,
    this.translation = true,
  });

  final CatbotTrack track;
  final Widget cover;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final Object? seekTarget;
  final CatbotSignal signal;
  final bool playing;
  final Duration duration;

  /// 播放方式：`in order`、`loop all`、`loop one`、`shuffle`。
  final String mode;

  /// 不传时按应用深浅色取纸色或反相配色。
  final CatbotTone? tone;
  final bool lyricsLoading, translation;
  final VoidCallback onToggle, onPrevious, onNext, onClose;
  final VoidCallback? onChooseMode;
  final VoidCallback onCycleMode, onOpenQueue, onMore;
  final ValueChanged<Duration> onSeek;

  @override
  State<CatbotLyricsPage> createState() => _CatbotLyricsPageState();
}

class _CatbotLyricsPageState extends State<CatbotLyricsPage> with VisualTicks {
  late final _frame = CatbotFrame(widget.signal)
    ..track = widget.seekTarget ?? widget.track.id;
  var _elapsed = 0.0;
  var _reduced = false;
  var _rate = VisualRate.motion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _rate = _reduced ? VisualRate.progress : VisualRate.animation(context);
    _updateFrame();
  }

  @override
  void didUpdateWidget(CatbotLyricsPage old) {
    super.didUpdateWidget(old);
    _frame.signal = widget.signal;
    _frame.track = widget.seekTarget ?? widget.track.id;
    _updateFrame();
  }

  @override
  void dispose() {
    _frame.dispose();
    super.dispose();
  }

  @override
  void onVisualTick(Duration delta) {
    _elapsed += delta.inMicroseconds / 1e6;
    _updateFrame();
  }

  void _updateFrame() {
    _frame.advance(
      position: widget.clock.position(),
      duration: widget.duration,
      playing: widget.playing,
      rotation: _reduced ? 0 : _elapsed,
      elapsed: _elapsed,
    );
    visualRate = widget.playing || _frame.settling ? _rate : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tone ?? CatbotTone.of(Theme.of(context).brightness);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: t.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // 播放页的整页路由里没有 Material，这里自带一层，文字和按钮水波才有默认样式。
      child: Material(
        color: t.bg,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  tone: t,
                  onClose: widget.onClose,
                  onMore: widget.onMore,
                ),
                _Readout(frame: _frame, tone: t),
                const SizedBox(height: 6),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => _stage(t, box),
                  ),
                ),
                _Transport(
                  tone: t,
                  playing: widget.playing,
                  mode: widget.mode,
                  onToggle: widget.onToggle,
                  onPrevious: widget.onPrevious,
                  onNext: widget.onNext,
                  onCycleMode: widget.onCycleMode,
                  onChooseMode: widget.onChooseMode,
                  onOpenQueue: widget.onOpenQueue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stage(CatbotTone tone, BoxConstraints box) {
    final orbit = _OrbitPanel(
      frame: _frame,
      tone: tone,
      track: widget.track,
      cover: widget.cover,
    );
    final split = box.maxWidth >= 500 && box.maxWidth > box.maxHeight;
    final font = MediaQuery.textScalerOf(context).scale(14);
    // 正常竖屏中，仪表、歌词和间距约占 390，封面再留至少 160。
    final compact =
        split ||
        box.maxHeight < 550 + (font - 14).clamp(0, double.infinity) * 12;
    final panels = [
      _InstrumentPanel(
        frame: _frame,
        tone: tone,
        track: widget.track,
        onSeek: compact ? null : widget.onSeek,
      ),
      const SizedBox(height: 8),
      CatbotDeck(
        lines: widget.lines,
        clock: widget.clock,
        frame: _frame,
        tone: tone,
        playing: widget.playing,
        translation: widget.translation,
        loading: widget.lyricsLoading,
      ),
    ];
    if (!compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: orbit),
          const SizedBox(height: 8),
          ...panels,
        ],
      );
    }
    // 短屏只滚动内容，进度和播放键保持可用。横屏把封面留在左侧。
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!split) ...[
                  SizedBox(height: box.maxWidth.clamp(160, 208), child: orbit),
                  const SizedBox(height: 8),
                ],
                ...panels,
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        CatbotWaveform(frame: _frame, tone: tone, onSeek: widget.onSeek),
      ],
    );
    if (!split) return body;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: orbit),
        const SizedBox(width: 8),
        Expanded(child: body),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.tone,
    required this.onClose,
    required this.onMore,
  });

  final CatbotTone tone;
  final VoidCallback onClose, onMore;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        IconButton(
          style: _plain,
          onPressed: onClose,
          tooltip: 'Close',
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: tone.primary),
        ),
        Container(width: 6, height: 6, color: tone.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'CATBOT:3  //  AUDIO STAGE',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: catbotText(
              12.5,
              tone.primary,
              weight: FontWeight.w600,
              spacing: .6,
            ),
          ),
        ),
        IconButton(
          style: _plain,
          onPressed: onMore,
          tooltip: 'More',
          icon: Icon(Icons.more_horiz_rounded, color: tone.primary),
        ),
      ],
    ),
  );
}

/// ELAPSED、REMAIN、POS 三个读数，逐帧更新。
class _Readout extends StatelessWidget {
  const _Readout({required this.frame, required this.tone});

  final CatbotFrame frame;
  final CatbotTone tone;

  @override
  Widget build(BuildContext context) {
    final label = catbotText(
      8.5,
      tone.p(.55),
      weight: FontWeight.w600,
      spacing: .8,
    );
    final value = catbotText(10.5, tone.p(.92));
    Widget item(String l, String v) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l, style: label),
        const SizedBox(width: 6),
        Text(v, style: value),
      ],
    );
    Widget rule() => Container(
      width: .8,
      height: 9,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      color: tone.i(.22),
    );
    return SizedBox(
      height: 18,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        // 窄屏或放大字号时整行等比缩小，不截断读数。
        child: LayoutBuilder(
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: box.maxWidth),
              child: _readings(item, rule),
            ),
          ),
        ),
      ),
    );
  }

  Widget _readings(
    Widget Function(String, String) item,
    Widget Function() rule,
  ) => ListenableBuilder(
    listenable: frame,
    builder: (context, _) {
      final at = frame.shown;
      final left = frame.duration - at;
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          item('ELAPSED', catbotClock(at)),
          rule(),
          item(
            'REMAIN',
            '-${catbotClock(left.isNegative ? Duration.zero : left)}',
          ),
          rule(),
          item(
            'POS',
            '${(frame.progress * 100).toStringAsFixed(1).padLeft(4, '0')}%',
          ),
        ],
      );
    },
  );
}

/// 网格底的圆环面板，四角放 BPM（带节拍游标）、时长、编码与输出判定。
class _OrbitPanel extends StatelessWidget {
  const _OrbitPanel({
    required this.frame,
    required this.tone,
    required this.track,
    required this.cover,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final CatbotTrack track;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final bpm = frame.signal.bpm;
    return DecoratedBox(
      decoration: BoxDecoration(color: tone.p(.035)),
      child: CustomPaint(
        painter: _Grid(tone),
        foregroundPainter: _Corners(tone),
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: CatbotOrbit(frame: frame, tone: tone, cover: cover),
              ),
            ),
            Positioned(
              left: 10,
              top: 9,
              child: _Reading(
                'BPM',
                bpm?.toStringAsFixed(0),
                tone: tone,
                below: bpm == null
                    ? null
                    : _TempoRail(frame: frame, tone: tone),
              ),
            ),
            Positioned(
              right: 10,
              top: 9,
              child: ListenableBuilder(
                listenable: frame,
                builder: (context, _) => _Reading(
                  'DURATION',
                  frame.duration > Duration.zero
                      ? catbotShortClock(frame.duration)
                      : null,
                  tone: tone,
                  end: true,
                ),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 9,
              child: _Reading('CODEC', track.codec, tone: tone),
            ),
            Positioned(
              right: 10,
              bottom: 9,
              child: _Reading('OUTPUT', track.output, tone: tone, end: true),
            ),
          ],
        ),
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading(
    this.label,
    this.value, {
    required this.tone,
    this.end = false,
    this.below,
  });

  final String label;
  final String? value;
  final CatbotTone tone;
  final bool end;
  final Widget? below;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 92),
    child: Column(
      crossAxisAlignment: end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: catbotText(
            8.5,
            tone.p(.58),
            weight: FontWeight.w600,
            spacing: .8,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value ?? '—',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: catbotText(15, tone.p(value == null ? .26 : 1)),
        ),
        if (below != null) ...[const SizedBox(height: 4), below!],
      ],
    ),
  );
}

/// BPM 下的节拍轨：八格刻度，强调色游标两拍一个来回。
class _TempoRail extends StatelessWidget {
  const _TempoRail({required this.frame, required this.tone});

  final CatbotFrame frame;
  final CatbotTone tone;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 52,
    height: 8,
    child: RepaintBoundary(child: CustomPaint(painter: _Rail(frame, tone))),
  );
}

class _Rail extends CustomPainter {
  _Rail(this.frame, this.tone) : super(repaint: frame);

  final CatbotFrame frame;
  final CatbotTone tone;

  /// 一道底线和九根刻度（两端与正中更长），强调色游标两拍一个来回，
  /// 走过的那段底线也染上强调色。
  @override
  void paint(Canvas canvas, Size size) {
    final base = size.height - 1;
    final tick = Paint()..color = tone.i(.26);
    final major = Paint()..color = tone.p(.5);
    for (var i = 0; i <= 8; i++) {
      final long = i % 4 == 0;
      final x = (size.width - .8) * i / 8;
      final h = long ? 5.0 : 2.6;
      canvas.drawRect(Rect.fromLTWH(x, base - h, .8, h), long ? major : tick);
    }
    canvas.drawRect(Rect.fromLTWH(0, base, size.width, .8), tick);
    final x = frame.beat() * size.width;
    canvas.drawRect(
      Rect.fromLTWH(0, base - .2, x, 1.2),
      Paint()..color = tone.a(.7),
    );
    canvas.drawRect(
      Rect.fromLTWH(x - 1, -1, 2, size.height + 1),
      Paint()..color = tone.accent,
    );
  }

  @override
  bool shouldRepaint(_Rail old) => old.tone != tone;
}

/// 面板四角的细线角标，像仪器面板的定位记号。
class _Corners extends CustomPainter {
  const _Corners(this.tone);

  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = tone.p(.34);
    const reach = 7.0, w = .9;
    for (final (x, left) in [(0.0, true), (size.width, false)]) {
      for (final (y, top) in [(0.0, true), (size.height, false)]) {
        canvas.drawRect(
          Rect.fromLTWH(left ? x : x - reach, top ? y : y - w, reach, w),
          paint,
        );
        canvas.drawRect(
          Rect.fromLTWH(left ? x : x - w, top ? y : y - reach, w, reach),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Corners old) => old.tone != tone;
}

class _Grid extends CustomPainter {
  _Grid(this.tone);

  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = tone.p(.06);
    const step = 19.0;
    for (var x = 7.0; x < size.width; x += step) {
      canvas.drawRect(Rect.fromLTWH(x, 0, .6, size.height), line);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, .6), line);
    }
  }

  @override
  bool shouldRepaint(_Grid old) => old.tone != tone;
}

/// 曲目与仪表：出处、滚动标题、歌手与规格，下面是频谱和可拖动的波形。
class _InstrumentPanel extends StatelessWidget {
  const _InstrumentPanel({
    required this.frame,
    required this.tone,
    required this.track,
    required this.onSeek,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final CatbotTrack track;
  final ValueChanged<Duration>? onSeek;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: tone.p(.035)),
    position: DecorationPosition.background,
    child: CustomPaint(
      foregroundPainter: _Corners(tone),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              track.album.isEmpty ? 'FROM  /  —' : 'FROM  /  ${track.album}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: catbotText(9.5, tone.p(.6), spacing: .4),
            ),
            const SizedBox(height: 2),
            SizedBox(
              height: (MediaQuery.textScalerOf(context).scale(26) * 1.15 + 2)
                  .clamp(32, double.infinity),
              child: _RollingTitle(track.title, frame: frame, tone: tone),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: catbotText(14, tone.primary),
                  ),
                ),
                if (track.quality != null) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Align(
                      alignment: Alignment.bottomRight,
                      child: Text(
                        track.quality!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: catbotText(11.5, tone.p(.94)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Container(height: .8, color: tone.i(.14)),
            const SizedBox(height: 12),
            CatbotSpectrum(frame: frame, tone: tone),
            if (onSeek != null) ...[
              const SizedBox(height: 8),
              CatbotWaveform(frame: frame, tone: tone, onSeek: onSeek),
            ],
          ],
        ),
      ),
    ),
  );
}

/// 标题放不下时：停 3 秒，以每秒 80 px 左移到末尾，停 0.7 秒，0.45 秒退回。
class _RollingTitle extends StatelessWidget {
  const _RollingTitle(this.title, {required this.frame, required this.tone});

  final String title;
  final CatbotFrame frame;
  final CatbotTone tone;

  @override
  Widget build(BuildContext context) {
    final style = catbotText(
      26,
      tone.primary,
      weight: FontWeight.w500,
      height: 1.15,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: title, style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final extra = painter.width - box.maxWidth;
        painter.dispose();
        final text = Text(title, maxLines: 1, softWrap: false, style: style);
        if (extra <= 0) {
          return Align(alignment: Alignment.centerLeft, child: text);
        }
        return ClipRect(
          child: ListenableBuilder(
            listenable: frame,
            builder: (context, child) {
              final travel = extra / 80;
              final cycle = 3 + travel + .7 + .45;
              final phase = frame.rotation % cycle;
              final shift = phase > 3 + travel + .7
                  ? extra * (1 - (phase - 3 - travel - .7) / .45)
                  : ((phase - 3).clamp(0, double.infinity) * 80).clamp(
                      0,
                      extra,
                    );
              return Transform.translate(
                offset: Offset(-shift.toDouble(), 0),
                child: child,
              );
            },
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: text,
            ),
          ),
        );
      },
    );
  }
}

/// 底部操作台：顶上一道带刻度的细线，刻度对准每个键。两侧是播放方式和队列，
/// 图标下带一行小字；中间的播放键用四角括号框住，播放时括号是强调色，按下时收紧。
class _Transport extends StatelessWidget {
  const _Transport({
    required this.tone,
    required this.playing,
    required this.mode,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onCycleMode,
    this.onChooseMode,
    required this.onOpenQueue,
  });

  final CatbotTone tone;
  final bool playing;
  final String mode;
  final VoidCallback? onChooseMode;
  final VoidCallback onToggle, onPrevious, onNext, onCycleMode, onOpenQueue;

  @override
  Widget build(BuildContext context) {
    final soft = tone.p(.62);
    final modeIcon = switch (mode) {
      'loop one' => Icons.repeat_one_rounded,
      'shuffle' => Icons.shuffle_rounded,
      'in order' => Icons.trending_flat_rounded,
      'local smart radio' => Icons.radio_rounded,
      'podcast' => Icons.podcasts_rounded,
      _ => Icons.repeat_rounded,
    };
    final modeText = switch (mode) {
      'local smart radio' => 'RADIO',
      final m => m.toUpperCase(),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: CustomPaint(
        painter: _ConsoleRule(tone),
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              Expanded(
                child: _Key(
                  icon: modeIcon,
                  label: modeText,
                  tooltip: mode,
                  color: soft,
                  tone: tone,
                  onTap: onCycleMode,
                  onLongPress: onChooseMode,
                ),
              ),
              Expanded(
                child: _Key(
                  icon: Icons.skip_previous_rounded,
                  tooltip: 'Previous',
                  color: tone.primary,
                  size: 27,
                  tone: tone,
                  onTap: onPrevious,
                ),
              ),
              Expanded(
                child: _PlayKey(tone: tone, playing: playing, onTap: onToggle),
              ),
              Expanded(
                child: _Key(
                  icon: Icons.skip_next_rounded,
                  tooltip: 'Next',
                  color: tone.primary,
                  size: 27,
                  tone: tone,
                  onTap: onNext,
                ),
              ),
              Expanded(
                child: _Key(
                  icon: Icons.queue_music_rounded,
                  label: 'QUEUE',
                  tooltip: 'Queue',
                  color: soft,
                  tone: tone,
                  onTap: onOpenQueue,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 操作台顶线：一道细线，五个键的中心各有一根短刻度，播放键那根是强调色。
class _ConsoleRule extends CustomPainter {
  const _ConsoleRule(this.tone);

  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = tone.i(.12);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, .8), line);
    final tick = Paint()..color = tone.p(.3);
    for (var i = 0; i < 5; i++) {
      final x = size.width * (i + .5) / 5;
      canvas.drawRect(
        Rect.fromLTWH(x - .45, 0, .9, 3.5),
        i == 2 ? (Paint()..color = tone.accent) : tick,
      );
    }
  }

  @override
  bool shouldRepaint(_ConsoleRule old) => old.tone != tone;
}

/// 只有图标（可带一行小字）的键，按下时稍微缩一下，不铺底色。
class _Key extends StatefulWidget {
  const _Key({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.tone,
    required this.onTap,
    this.onLongPress,
    this.label,
    this.size = 21,
  });

  final IconData icon;
  final String tooltip;
  final String? label;
  final Color color;
  final CatbotTone tone;
  final double size;
  final VoidCallback? onLongPress;
  final VoidCallback onTap;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  var _down = false;

  @override
  Widget build(BuildContext context) => _Pressable(
    tooltip: widget.tooltip,
    onTap: widget.onTap,
    onLongPress: widget.onLongPress,
    onDown: (down) => setState(() => _down = down),
    // 图标都压在同一条中线上，小字挂在图标下方，不把图标顶高。
    child: AnimatedScale(
      scale: _down ? .88 : 1,
      duration: const Duration(milliseconds: 110),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(widget.icon, size: widget.size, color: widget.color),
          if (widget.label != null)
            Positioned(
              top: widget.size + 4,
              child: Text(
                widget.label!,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: catbotText(
                  7.5,
                  widget.tone.p(.5),
                  weight: FontWeight.w600,
                  spacing: .9,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 播放键：48 见方的四角括号框，中间是播放 / 暂停图标。
class _PlayKey extends StatefulWidget {
  const _PlayKey({
    required this.tone,
    required this.playing,
    required this.onTap,
  });

  final CatbotTone tone;
  final bool playing;
  final VoidCallback onTap;

  @override
  State<_PlayKey> createState() => _PlayKeyState();
}

class _PlayKeyState extends State<_PlayKey> {
  var _down = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tone;
    return _Pressable(
      tooltip: widget.playing ? 'Pause' : 'Play',
      onTap: widget.onTap,
      onDown: (down) => setState(() => _down = down),
      child: SizedBox.square(
        dimension: 50,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedScale(
              scale: _down ? .84 : 1,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: widget.playing ? t.accent : t.p(.45)),
                duration: const Duration(milliseconds: 220),
                builder: (context, color, _) => CustomPaint(
                  size: const Size.square(50),
                  painter: _Brackets(color ?? t.accent),
                ),
              ),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(
                  scale: Tween(begin: .7, end: 1.0).animate(a),
                  child: child,
                ),
              ),
              child: Icon(
                widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(widget.playing),
                size: 32,
                color: t.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Brackets extends CustomPainter {
  const _Brackets(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const reach = 9.0, w = 1.8;
    for (final (x, left) in [(0.0, true), (size.width, false)]) {
      for (final (y, top) in [(0.0, true), (size.height, false)]) {
        canvas.drawRect(
          Rect.fromLTWH(left ? x : x - reach, top ? y : y - w, reach, w),
          paint,
        );
        canvas.drawRect(
          Rect.fromLTWH(left ? x : x - w, top ? y : y - reach, w, reach),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Brackets old) => old.color != color;
}

/// 键的公共手势：整格可点，带触感和读屏标签，按下状态交给调用方画。
class _Pressable extends StatelessWidget {
  const _Pressable({
    required this.tooltip,
    required this.onTap,
    required this.onDown,
    required this.child,
    this.onLongPress,
  });

  final String tooltip;
  final VoidCallback onTap;
  final ValueChanged<bool> onDown;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    triggerMode: onLongPress == null ? null : TooltipTriggerMode.manual,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: GestureDetector(
        onLongPress: onLongPress,
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => onDown(true),
        onTapCancel: () => onDown(false),
        onTapUp: (_) => onDown(false),
        onTap: () {
          EchoHaptics.selectionClick(context);
          onTap();
        },
        child: Center(child: child),
      ),
    ),
  );
}

/// 舞台上的按钮只有图标，按下、悬停都不铺圆底。
const _plain = ButtonStyle(
  overlayColor: WidgetStatePropertyAll(Color(0x00000000)),
);
