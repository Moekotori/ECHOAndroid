import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../../../design/page_activity.dart';
import '../../../design/visual_ticks.dart';
import '../../library/track.dart';
import '../../lyrics/catbot/catbot_deck.dart';
import '../../lyrics/catbot/catbot_frame.dart';
import '../../lyrics/catbot/catbot_instruments.dart' show CatbotSpectrum;
import '../../lyrics/catbot/catbot_orbit.dart';
import '../../lyrics/catbot/catbot_page.dart' show CatbotTrack;
import '../../lyrics/catbot/catbot_tone.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../player/catbot_live_signal.dart';
import '../../player/output_verdict.dart';
import '../../player/player_controller.dart'
    show PlayerController, PlayerScope;
import '../../settings/output_info.dart';
import '../../settings/settings_controller.dart';

/// CatBot:3 在上屏的无控件拼装。
///
/// 作者整页的顶栏（关闭/更多）、传输行五键和可拖动的波形定位条都留在播放页，
/// 这里只重用观赏件：圆环面板、频谱、文字读数与歌词台。行模式的静态歌词由
/// 下屏翻页推 [LyricsClock]，[CatbotDeck] 直接跟着走。
class DuoCatbotSkin extends StatefulWidget {
  const DuoCatbotSkin({
    super.key,
    required this.track,
    required this.lines,
    required this.clock,
    required this.loading,
  });

  final Track track;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool loading;

  @override
  State<DuoCatbotSkin> createState() => _DuoCatbotSkinState();
}

class _DuoCatbotSkinState extends State<DuoCatbotSkin>
    with VisualTicks, PageActivity {
  final _signal = LiveCatbotSignal();
  late final _frame = CatbotFrame(_signal);
  PlayerController? _player;
  var _elapsed = 0.0;
  var _reduced = false;

  @override
  void didUpdateWidget(DuoCatbotSkin old) {
    super.didUpdateWidget(old);
    _updateFrame();
  }

  @override
  void dispose() {
    _signal.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  void onPageActivityChanged(bool active) {
    if (!active) {
      _signal.listening = false;
      visualRate = null;
    }
  }

  /// 频谱与播放页同源：本机播放且页面可见时才读原生链路，其余时刻柱子落下。
  void _syncSignal(PlayerController player) {
    _signal.listening = pageActive && player.isNative && player.playing;
  }

  @override
  void onVisualTick(Duration delta) {
    _elapsed += delta.inMicroseconds / 1e6;
    _updateFrame();
  }

  void _updateFrame() {
    final player = _player;
    if (player == null) return;
    _frame.advance(
      position: player.position,
      duration: player.duration,
      playing: player.playing,
      rotation: _reduced ? 0 : _elapsed,
      elapsed: _elapsed,
    );
    visualRate = player.playing && !_reduced ? VisualRate.display : null;
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    _player = player;
    _reduced = Motion.reduced(context);
    _syncSignal(player);
    _updateFrame();
    final t = CatbotTone.of(Theme.of(context).brightness);
    final song = widget.track;
    final stage = CatbotTrack(
      id: song.id,
      title: song.title,
      artist: song.artist,
      album: song.album,
      quality: _quality(song),
      codec: song.quality.codec.isEmpty ? null : song.quality.codec,
      output:
          outputVerdict(OutputInfo.of(context), SettingsScope.of(context))
              .verdict,
    );
    return ColoredBox(
      color: t.bg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Readout(frame: _frame, tone: t),
              const SizedBox(height: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) =>
                      _stage(t, box, stage, player.playing),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 横屏左圆环右文字，窄屏纵向排；两版都不放任何键与定位条。
  Widget _stage(
    CatbotTone tone,
    BoxConstraints box,
    CatbotTrack stage,
    bool playing,
  ) {
    final orbit = _OrbitPanel(
      frame: _frame,
      tone: tone,
      track: stage,
      cover: CoverImage(widget.track.cover, radius: 0, border: false),
    );
    final panel = _InstrumentPanel(frame: _frame, tone: tone, track: stage);
    final deck = CatbotDeck(
      lines: widget.lines,
      clock: widget.clock,
      frame: _frame,
      tone: tone,
      playing: playing,
      translation: SettingsScope.of(context).flag('translation'),
      loading: widget.loading,
    );
    final spectrum = CatbotSpectrum(frame: _frame, tone: tone);
    final wide = box.maxWidth >= 500 && box.maxWidth > box.maxHeight;
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: orbit),
          const SizedBox(height: 8),
          spectrum,
          const SizedBox(height: 8),
          panel,
          const SizedBox(height: 8),
          deck,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 45,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: orbit),
              const SizedBox(height: 8),
              spectrum,
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              panel,
              const SizedBox(height: 8),
              Expanded(child: deck),
            ],
          ),
        ),
      ],
    );
  }
}

/// 网格底的圆环面板：四角读数（BPM 带节拍轨、时长、编码、输出）与封面圆环。
/// 外圈进度弧是装饰的一部分，保留只读画面。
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
  const _Grid(this.tone);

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

/// 角落里的一组小读数：标签在上，值缺了显示淡色「—」。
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
          style: catbotText(8.5, tone.p(.58), weight: FontWeight.w600,
              spacing: .8),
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

/// 顶部读数行：ELAPSED、REMAIN、POS 三个纯展示读数，逐帧更新。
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
              child: ListenableBuilder(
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 文字读数面板：出处、滚动标题、歌手与曲目规格。
class _InstrumentPanel extends StatelessWidget {
  const _InstrumentPanel({
    required this.frame,
    required this.tone,
    required this.track,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final CatbotTrack track;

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

/// 曲目本身的规格，与单屏 CatbotPlayer 同源：`24 bit / 96 kHz`、`320 kbps`、`DSD64`。
String? _quality(Track track) {
  final q = track.quality;
  String khz(double k) => '${k == k.roundToDouble() ? k.round() : k} kHz';
  return switch (q.tier) {
    QualityTier.dsd => q.spec,
    QualityTier.lossy => q.spec.endsWith('k')
        ? '${q.spec.substring(0, q.spec.length - 1)} kbps'
        : q.spec,
    QualityTier.hiRes || QualityTier.lossless => () {
      final spec = q.spec.split('/');
      final bits = spec.length == 2 ? int.tryParse(spec.first) : null;
      final rate = track.sampleRateHz != null
          ? khz(track.sampleRateHz! / 1000)
          : spec.length == 2 && double.tryParse(spec.last) != null
          ? khz(double.parse(spec.last))
          : null;
      if (bits != null && rate != null) return '$bits bit / $rate';
      return rate;
    }(),
  };
}
