// 概念歌词样式候选的独立预览。每种样式像 Terminal Code 一样接管整个播放页，
// 把播放器整个变成另一样东西。只在本文件内绘制，确认要哪些后再做成正式样式（`ownsPlayer`）。
// 「消息」已做成正式样式，预览见 `tool/chat_lyrics_preview.dart`。
//
// flutter build web -t tool/lyrics_concepts_preview.dart -o <目录>
// `?look=board|led|rpg` 选样式，`?t=37.2` 停在第 37.2 秒（暂停）；长按切换样式。

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/player/player_glyphs.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  const MaterialApp(debugShowCheckedModeBanner: false, home: _Preview()),
);

enum _Look { board, led, rpg }

const _art = CoverArt(9);
const _title = '站台';
const _artist = '样例歌手';
const _album = '冬天很短';
const _length = Duration(minutes: 3, seconds: 52);
const _statusBar = 44.0, _homeBar = 26.0;
const _mono = TextStyle(
  fontFamily: 'EchoMono',
  fontSize: 11,
  letterSpacing: .4,
  fontFeatures: [FontFeature.tabularFigures()],
);

Color _hsl(double h, double s, double l, [double a = 1]) =>
    HSLColor.fromAHSL(a, h % 360, s, l).toColor();

String _clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

bool _isBreak(String s) => s.startsWith('（');

/// 预览里的播放状态：本地秒表模拟播放位置。
class _Play {
  final index = ValueNotifier(0);
  final sung = ValueNotifier(0.0);
  final pos = ValueNotifier(Duration.zero);
  final playing = ValueNotifier(true);

  /// 双击收藏过的句子（行号）。
  final liked = ValueNotifier<Set<int>>({});
  List<LyricLine> get lines => sampleLyrics;

  void seek(Duration p) => at(
    Duration(milliseconds: p.inMilliseconds.clamp(0, _length.inMilliseconds)),
  );

  void toggleLike(int k) {
    final next = {...liked.value};
    if (!next.remove(k)) next.add(k);
    liked.value = next;
  }

  void at(Duration p) {
    var lo = 0, hi = lines.length - 1, found = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].at <= p) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    index.value = found;
    final l = lines[found];
    final end = found + 1 < lines.length ? lines[found + 1].at : null;
    sung.value = l.hasWords ? l.sungChars(p, lineEnd: end) : 0;
    pos.value = p;
  }

  String text(int i) => i < 0 || i >= lines.length ? '' : lines[i].text;
  double get seconds => pos.value.inMilliseconds / 1000;
  double get fraction =>
      (pos.value.inMilliseconds / _length.inMilliseconds).clamp(0.0, 1.0);
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview>
    with SingleTickerProviderStateMixin {
  final _play = _Play();
  late _Look _look = _Look.values.firstWhere(
    (l) => l.name == Uri.base.queryParameters['look'],
    orElse: () => _Look.board,
  );
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    // 有 ?t 时停在那一刻（暂停），没有时从第 16 秒开始播放。可随时点暂停键继续。
    final t = double.tryParse(Uri.base.queryParameters['t'] ?? '');
    _play.at(Duration(milliseconds: ((t ?? 16) * 1000).round()));
    _play.playing.value = t == null;
    Duration? last;
    _ticker = createTicker((e) {
      final step = e - (last ?? e);
      last = e;
      if (_play.playing.value) _play.at(_play.pos.value + step);
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF000000),
    child: GestureDetector(
      onLongPress: () => setState(
        () => _look = _Look.values[(_look.index + 1) % _Look.values.length],
      ),
      child: switch (_look) {
        _Look.board => _Board(_play),
        _Look.led => _Led(_play),
        _Look.rpg => _Rpg(_play),
      },
    ),
  );
}

// ───────────────────────── 共用部件 ─────────────────────────

/// 把单个字栅格化成 n×n 的透明度表，点阵屏和像素字共用。
/// 字体（含网页端按需下载的中文回退字体）变化时清空重画。
class _Raster extends ChangeNotifier {
  _Raster._() {
    PaintingBinding.instance.systemFonts.addListener(_reset);
  }
  static final instance = _Raster._();

  final _done = <String, Uint8List>{};
  final _pending = <String>{};
  var _epoch = 0;
  var _queued = false;

  void _reset() {
    _epoch++;
    _done.clear();
    _pending.clear();
    notifyListeners();
  }

  Uint8List? get(String ch, int n, [FontWeight weight = FontWeight.w500]) {
    final key = '$n|${weight.value}|$ch';
    final hit = _done[key];
    if (hit != null) return hit;
    if (_pending.add(key)) unawaited(_draw(key, ch, n, weight, _epoch));
    return null;
  }

  Future<void> _draw(
    String key,
    String ch,
    int n,
    FontWeight weight,
    int epoch,
  ) async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          fontSize: n * .94,
          height: 1,
          fontWeight: weight,
          color: const Color(0xFFFFFFFF),
          fontFamilyFallback: const ['EchoUiSC'],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((n - tp.width) / 2, (n - tp.height) / 2));
    final img = await rec.endRecording().toImage(n, n);
    final data = await img.toByteData();
    img.dispose();
    if (epoch != _epoch || data == null) return;
    final bits = Uint8List(n * n);
    for (var i = 0; i < n * n; i++) {
      bits[i] = data.getUint8(i * 4 + 3);
    }
    _done[key] = bits;
    _pending.remove(key);
    if (_queued) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      notifyListeners();
    });
  }
}

/// 画一个栅格字：圆点（点阵屏）或方块（像素字）。[p] 是从左往右点亮的进度。
class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.bits,
    required this.n,
    required this.lit,
    this.rest,
    this.p = 1,
    this.round = false,
    this.dot = 1,
    this.glow = false,
    this.threshold = 96,
  });

  final Uint8List? bits;
  final int n;
  final Color lit;
  final Color? rest;
  final double p, dot;
  final bool round, glow;
  final int threshold;

  @override
  void paint(Canvas canvas, Size s) {
    final b = bits;
    if (b == null) return;
    final cell = s.width / n;
    final on = <Offset>[], off = <Offset>[];
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (b[y * n + x] <= threshold) continue;
        final o = Offset((x + .5) * cell, (y + .5) * cell);
        ((x + .5) / n <= p ? on : off).add(o);
      }
    }
    final paint = Paint()
      ..strokeWidth = cell * dot
      ..strokeCap = round ? StrokeCap.round : StrokeCap.square;
    if (rest != null && off.isNotEmpty) {
      canvas.drawPoints(ui.PointMode.points, off, paint..color = rest!);
    }
    if (on.isEmpty) return;
    if (glow) {
      canvas.drawPoints(
        ui.PointMode.points,
        on,
        Paint()
          ..strokeWidth = cell * 2
          ..strokeCap = StrokeCap.round
          ..color = lit.withValues(alpha: .28)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * .9),
      );
    }
    canvas.drawPoints(ui.PointMode.points, on, paint..color = lit);
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.bits != bits || old.p != p || old.lit != lit || old.rest != rest;
}

/// 像素字：每个字栅格成 n×n 方块，按 [px] 放大。[shown] 只显示前几个字（打字机）。
class _PixelText extends StatelessWidget {
  const _PixelText(this.text, {required this.color, this.n = 12, this.shown});

  final String text;
  final Color color;
  final int n;
  final int? shown;
  static const px = 2.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _Raster.instance,
    builder: (_, _) {
      final chars = text.characters.toList();
      final count = math.min(shown ?? chars.length, chars.length);
      return Wrap(
        runSpacing: px * 4,
        children: [
          for (var j = 0; j < count; j++)
            Padding(
              padding: EdgeInsets.only(right: px),
              child: chars[j] == ' '
                  ? SizedBox(width: n * px / 2, height: n * px)
                  // 西文和数字只占半格多，裁掉方格两侧的空白。
                  : SizedBox(
                      width: chars[j].codeUnitAt(0) < 128
                          ? (n * .6).round() * px
                          : n * px,
                      height: n * px,
                      child: ClipRect(
                        child: OverflowBox(
                          maxWidth: n * px,
                          child: CustomPaint(
                            size: Size.square(n * px),
                            painter: _GridPainter(
                              bits: _Raster.instance.get(chars[j], n),
                              n: n,
                              lit: color,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
        ],
      );
    },
  );
}

/// 走带控制：上一首、暂停、下一首，两侧各一个工具图标。
class _Transport extends StatelessWidget {
  const _Transport({required this.ink});
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final dim = ink.withValues(alpha: .55);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        PlayerGlyph(PlayerGlyphKind.heart, color: dim),
        PlayerGlyph(PlayerGlyphKind.previous, color: ink, size: 28),
        PlayerGlyph(PlayerGlyphKind.pause, color: ink, size: 44),
        PlayerGlyph(PlayerGlyphKind.next, color: ink, size: 28),
        PlayerGlyph(PlayerGlyphKind.queue, color: dim),
      ],
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron();
  static const color = Color(0xE6FFFFFF);
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(24), painter: _ChevronPainter(color));
}

class _ChevronPainter extends CustomPainter {
  _ChevronPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size s) => canvas.drawPath(
    Path()
      ..moveTo(s.width * .25, s.height * .4)
      ..lineTo(s.width * .5, s.height * .62)
      ..lineTo(s.width * .75, s.height * .4),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color,
  );
  @override
  bool shouldRepaint(_ChevronPainter old) => old.color != color;
}

// ───────────────────────── 站牌 ─────────────────────────

/// 站牌：播放页是一块机场/车站的翻牌显示屏。每句歌词是一班车，
/// 当前这班唱到哪个字，哪个字的翻牌就哗啦啦翻出来；换行时整块屏一起翻。
/// 进度是一条地铁线路图，每句歌词是一站。
class _Board extends StatelessWidget {
  const _Board(this.play);
  final _Play play;

  @override
  Widget build(BuildContext context) {
    final h = _art.hue;
    final accent = _hsl(h + 8, .85, .72);
    const ink = Color(0xFFF2F0EA);
    return ColoredBox(
      color: const Color(0xFF0B0B0D),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, _statusBar + 6, 20, _homeBar),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const _Chevron(),
                const Spacer(),
                ValueListenableBuilder<Duration>(
                  valueListenable: play.pos,
                  builder: (_, p, _) => Row(
                    children: [
                      for (final c in _clock(p).padLeft(5, '0').characters)
                        Padding(
                          padding: const EdgeInsets.only(left: 2),
                          child: c == ':'
                              ? const SizedBox(
                                  width: 8,
                                  child: Text(
                                    ':',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                )
                              : _Flap(c, w: 17, h: 25, size: 15, ink: ink),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '出发',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
                SizedBox(width: 10),
                Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'DEPARTURES',
                    style: TextStyle(
                      fontFamily: 'EchoMono',
                      fontSize: 12,
                      letterSpacing: 3,
                      fontWeight: FontWeight.w700,
                      color: Color(0x99F2F0EA),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '《$_title》 $_artist  ·  开往「$_album」',
              style: TextStyle(
                fontSize: 12.5,
                color: ink.withValues(alpha: .5),
              ),
            ),
            const SizedBox(height: 20),
            DefaultTextStyle(
              style: _mono.copyWith(
                fontSize: 10,
                letterSpacing: 1.6,
                color: ink.withValues(alpha: .38),
              ),
              child: const Row(
                children: [
                  SizedBox(width: 52, child: Text('时刻 TIME')),
                  SizedBox(width: 12),
                  Text('歌词 LYRIC'),
                  Spacer(),
                  Text('状态'),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(height: 1, color: const Color(0x1FFFFFFF)),
            ValueListenableBuilder<int>(
              valueListenable: play.index,
              builder: (_, i, _) => Column(
                children: [
                  for (var r = 0; r < 7; r++)
                    _BoardRow(
                      play: play,
                      k: i - 1 + r,
                      i: i,
                      ink: ink,
                      accent: accent,
                    ),
                ],
              ),
            ),
            const Spacer(),
            ValueListenableBuilder<Duration>(
              valueListenable: play.pos,
              builder: (_, p, _) => SizedBox(
                height: 30,
                child: CustomPaint(
                  painter: _MetroPainter(
                    stops: [
                      for (final l in play.lines)
                        if (!_isBreak(l.text))
                          l.at.inMilliseconds / _length.inMilliseconds,
                    ],
                    f: play.fraction,
                    accent: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            ValueListenableBuilder<int>(
              valueListenable: play.index,
              builder: (_, i, _) {
                final stations = [
                  for (final l in play.lines)
                    if (!_isBreak(l.text)) l,
                ];
                final at = stations.indexWhere((l) => l.at > play.lines[i].at);
                final passed = at < 0 ? stations.length : at;
                return Row(
                  children: [
                    Text('第 $passed 站', style: _mono.copyWith(color: accent)),
                    const Spacer(),
                    Text(
                      '共 ${stations.length} 站  ·  ${_clock(_length)}',
                      style: _mono.copyWith(color: ink.withValues(alpha: .4)),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 22),
            const _Transport(ink: ink),
            const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }
}

class _BoardRow extends StatelessWidget {
  const _BoardRow({
    required this.play,
    required this.k,
    required this.i,
    required this.ink,
    required this.accent,
  });
  final _Play play;
  final int k, i;
  final Color ink, accent;

  @override
  Widget build(BuildContext context) {
    final valid = k >= 0 && k < play.lines.length;
    final line = valid ? play.lines[k] : null;
    final text = line == null
        ? ''
        : _isBreak(line.text)
        ? line.text.replaceAll(RegExp('[（）]'), '')
        : line.text;
    final chars = text.characters.take(10).toList();
    final current = k == i;
    final past = k < i;
    final rowInk = current
        ? ink
        : past
        ? ink.withValues(alpha: .3)
        : ink.withValues(alpha: .7);

    Widget tiles(double sung) => Row(
      children: [
        for (var j = 0; j < 10; j++)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: _Flap(
              j < chars.length && (!current || !line!.hasWords || sung > j)
                  ? chars[j]
                  : '',
              w: 25,
              h: 34,
              size: 18,
              ink: rowInk,
            ),
          ),
      ],
    );

    return Container(
      height: 46,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(
              line == null ? '' : '0${_clock(line.at)}'.substring(0, 5),
              style: _mono.copyWith(
                fontSize: 12,
                color: current ? accent : rowInk,
              ),
            ),
          ),
          if (current && line!.hasWords)
            ValueListenableBuilder<double>(
              valueListenable: play.sung,
              builder: (_, s, _) => tiles(s),
            )
          else
            tiles(0),
          const Spacer(),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: current
                  ? accent
                  : past
                  ? const Color(0x33FFFFFF)
                  : const Color(0x00000000),
              boxShadow: current
                  ? [
                      BoxShadow(
                        color: accent.withValues(alpha: .6),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 翻牌：显示的字变化时快速翻过几张随机字，再停在新字上。
class _Flap extends StatefulWidget {
  const _Flap(
    this.char, {
    required this.w,
    required this.h,
    required this.size,
    required this.ink,
  });
  final String char;
  final double w, h, size;
  final Color ink;

  @override
  State<_Flap> createState() => _FlapState();
}

class _FlapState extends State<_Flap> with SingleTickerProviderStateMixin {
  static final _pool = {
    for (final l in sampleLyrics) ...l.text.characters,
    ...'0123456789'.characters,
  }.where((c) => !_isBreak(c) && c != '）').toList();

  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  @override
  void didUpdateWidget(_Flap old) {
    super.didUpdateWidget(old);
    if (old.char != widget.char) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, _) {
      final flipping = _c.isAnimating;
      final t = flipping ? _c.value : 1.0;
      final shown = t >= .78
          ? widget.char
          : _pool[(widget.char.hashCode + (t * 11).floor() * 7) % _pool.length];
      final fold = t >= .78 ? 0.0 : (math.cos(t * math.pi * 5.5)).abs();
      final w = widget.w, h = widget.h;
      return SizedBox(
        width: w,
        height: h,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF26262B),
                      Color(0xFF202024),
                      Color(0xFF1A1A1E),
                      Color(0xFF1E1E22),
                    ],
                    stops: [0, .5, .5, 1],
                  ),
                ),
              ),
            ),
            Center(
              child: Text(
                shown,
                style: TextStyle(
                  fontSize: widget.size,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: widget.ink,
                ),
              ),
            ),
            if (fold > 0)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: h / 2,
                child: Transform(
                  alignment: Alignment.bottomCenter,
                  transform: Matrix4.diagonal3Values(1, fold, 1),
                  child: Container(
                    decoration: const BoxDecoration(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                      color: Color(0xFF2E2E34),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: h / 2 - .5,
              height: 1,
              child: const ColoredBox(color: Color(0xFF0B0B0D)),
            ),
          ],
        ),
      );
    },
  );
}

/// 地铁线路图：每句歌词一站，已过的路段用强调色加粗，当前位置是一节小车厢。
class _MetroPainter extends CustomPainter {
  _MetroPainter({required this.stops, required this.f, required this.accent});
  final List<double> stops;
  final double f;
  final Color accent;

  @override
  void paint(Canvas canvas, Size s) {
    final y = s.height / 2;
    final x = s.width * f;
    canvas.drawLine(
      Offset(0, y),
      Offset(s.width, y),
      Paint()
        ..strokeWidth = 2
        ..color = const Color(0x2EFFFFFF),
    );
    canvas.drawLine(
      Offset(0, y),
      Offset(x, y),
      Paint()
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..color = accent,
    );
    for (final st in stops) {
      final sx = s.width * st;
      final done = st <= f;
      canvas.drawCircle(
        Offset(sx, y),
        3.2,
        Paint()..color = done ? accent : const Color(0xFF0B0B0D),
      );
      canvas.drawCircle(
        Offset(sx, y),
        3.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = done ? accent : const Color(0x66FFFFFF),
      );
    }
    final car = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(x, y), width: 16, height: 9),
      const Radius.circular(3),
    );
    canvas.drawRRect(car, Paint()..color = const Color(0xFFF2F0EA));
    canvas.drawRect(
      Rect.fromCenter(center: Offset(x + 3, y - 1), width: 5, height: 3),
      Paint()..color = const Color(0xFF0B0B0D),
    );
  }

  @override
  bool shouldRepaint(_MetroPainter old) => old.f != f;
}

// ───────────────────────── 点阵 ─────────────────────────

/// 点阵：播放页是一块 LED 点阵屏。当前句用大号点阵字亮在主屏上，
/// 逐字时间从左往右点亮每个字的灯珠；顶上一条跑马灯滚动曲名，
/// 下面小屏预告下一句，进度是一排灯珠。灯珠颜色取自封面。
class _Led extends StatelessWidget {
  const _Led(this.play);
  final _Play play;

  static const _n = 18, _gap = 2;

  @override
  Widget build(BuildContext context) {
    final h = _art.hue;
    final lit = _hsl(h + 6, .95, .74);
    final off = const Color(0xFFFFFFFF).withValues(alpha: .055);
    const ink = Color(0xFFEDEBF0);
    return ColoredBox(
      color: const Color(0xFF060607),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, _statusBar + 6, 20, _homeBar),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            const cols = 4 * (_n + _gap) + _gap;
            final cell = w / cols;
            const rows = 3 * _n + 4 * _gap;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const _Chevron(),
                    const Spacer(),
                    PlayerGlyph(
                      PlayerGlyphKind.more,
                      color: ink.withValues(alpha: .7),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _Housing(
                  child: _Marquee(
                    play: play,
                    text: '$_title · $_artist · $_album · ',
                    width: w - 20,
                    lit: lit.withValues(alpha: .85),
                    off: off,
                  ),
                ),
                const Spacer(),
                _Housing(
                  child: SizedBox(
                    width: cols * cell - 20,
                    height: rows * cell * (cols * cell - 20) / (cols * cell),
                    child: FittedBox(
                      child: SizedBox(
                        width: cols * cell,
                        height: rows * cell,
                        child: ValueListenableBuilder<int>(
                          valueListenable: play.index,
                          builder: (_, i, _) => _LedMain(
                            play: play,
                            i: i,
                            cell: cell,
                            cols: cols,
                            rows: rows,
                            lit: lit,
                            off: off,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      'NEXT',
                      style: _mono.copyWith(
                        fontSize: 10,
                        letterSpacing: 2,
                        color: ink.withValues(alpha: .35),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ValueListenableBuilder<int>(
                      valueListenable: play.index,
                      builder: (_, i, _) => _DotLine(
                        play.text(i + 1),
                        n: 12,
                        cell: 1.9,
                        color: lit.withValues(alpha: .4),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                ValueListenableBuilder<Duration>(
                  valueListenable: play.pos,
                  builder: (_, p, _) => Column(
                    children: [
                      SizedBox(
                        height: 8,
                        child: CustomPaint(
                          size: Size(w, 8),
                          painter: _BeadPainter(play.fraction, lit, off),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            _clock(p),
                            style: _mono.copyWith(
                              color: lit.withValues(alpha: .8),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _clock(_length),
                            style: _mono.copyWith(
                              color: ink.withValues(alpha: .35),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                const _Transport(ink: ink),
                const SizedBox(height: 14),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 点阵屏外壳：深色面板加一圈发丝边。
class _Housing extends StatelessWidget {
  const _Housing({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xFF0D0D10),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0x14FFFFFF)),
    ),
    child: child,
  );
}

class _LedMain extends StatelessWidget {
  const _LedMain({
    required this.play,
    required this.i,
    required this.cell,
    required this.cols,
    required this.rows,
    required this.lit,
    required this.off,
  });
  final _Play play;
  final int i, cols, rows;
  final double cell;
  final Color lit, off;

  @override
  Widget build(BuildContext context) {
    const n = _Led._n, gap = _Led._gap;
    final line = play.lines[i];
    final chars = line.text.characters.toList();
    // 均分成最多两行，每行最多五个字。
    // 均分成最多三行，每行最多四个字。
    final rowCount = math.max(1, (chars.length / 4).ceil());
    final perRow = (chars.length / rowCount).ceil();
    final rowsOf = [
      for (var r = 0; r < chars.length; r += math.max(1, perRow))
        chars.sublist(r, math.min(r + perRow, chars.length)),
    ];
    final top = (rows - (rowsOf.length * (n + gap) - gap)) ~/ 2;
    return ListenableBuilder(
      listenable: Listenable.merge([_Raster.instance, play.sung]),
      builder: (_, _) {
        final sung = line.hasWords ? play.sung.value : chars.length.toDouble();
        final placed = <Widget>[];
        var at = 0;
        for (var r = 0; r < rowsOf.length; r++) {
          final row = rowsOf[r];
          final width = row.length * (n + gap) - gap;
          final left = (cols - width) ~/ 2;
          for (var j = 0; j < row.length; j++) {
            placed.add(
              Positioned(
                left: (left + j * (n + gap)) * cell,
                top: (top + r * (n + gap)) * cell,
                width: n * cell,
                height: n * cell,
                child: CustomPaint(
                  painter: _GridPainter(
                    bits: _Raster.instance.get(row[j], n, FontWeight.w700),
                    n: n,
                    lit: lit,
                    rest: lit.withValues(alpha: .2),
                    p: (sung - at).clamp(0.0, 1.0),
                    round: true,
                    dot: .74,
                    glow: true,
                    threshold: 110,
                  ),
                ),
              ),
            );
            at += row[j].length;
          }
        }
        return Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _OffGrid(cols, rows, off)),
            ),
            ...placed,
          ],
        );
      },
    );
  }
}

/// 没亮的灯珠铺满整块屏。
class _OffGrid extends CustomPainter {
  _OffGrid(this.cols, this.rows, this.color);
  final int cols, rows;
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    final cell = s.width / cols;
    canvas.drawPoints(
      ui.PointMode.points,
      [
        for (var y = 0; y < rows; y++)
          for (var x = 0; x < cols; x++)
            Offset((x + .5) * cell, (y + .5) * cell),
      ],
      Paint()
        ..strokeWidth = cell * .62
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_OffGrid old) => false;
}

/// 一行小点阵字，不带底板。
class _DotLine extends StatelessWidget {
  const _DotLine(
    this.text, {
    required this.n,
    required this.cell,
    required this.color,
  });
  final String text;
  final int n;
  final double cell;
  final Color color;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _Raster.instance,
    builder: (_, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in text.characters)
          Padding(
            padding: EdgeInsets.only(right: cell * 2),
            child: CustomPaint(
              size: Size.square(n * cell),
              painter: _GridPainter(
                bits: _Raster.instance.get(c, n),
                n: n,
                lit: color,
                round: true,
                dot: .8,
              ),
            ),
          ),
      ],
    ),
  );
}

/// 跑马灯：按播放时间一格一格往左走，像真的点阵屏那样跳格。
class _Marquee extends StatelessWidget {
  const _Marquee({
    required this.play,
    required this.text,
    required this.width,
    required this.lit,
    required this.off,
  });
  final _Play play;
  final String text;
  final double width;
  final Color lit, off;

  static const _n = 12;
  static const _cell = 2.3;

  @override
  Widget build(BuildContext context) {
    final cols = (width / _cell).floor();
    final chars = text.characters.toList();
    final span = chars.length * (_n + 1);
    return SizedBox(
      width: cols * _cell,
      height: (_n + 2) * _cell,
      child: ListenableBuilder(
        listenable: Listenable.merge([_Raster.instance, play.pos]),
        builder: (_, _) {
          final shift = (play.seconds * 9).floor() % span;
          return ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: _OffGrid(cols, _n + 2, off)),
                ),
                for (var copy = 0; copy < 2; copy++)
                  for (var j = 0; j < chars.length; j++)
                    if ((j * (_n + 1) + copy * span - shift) > -_n &&
                        (j * (_n + 1) + copy * span - shift) < cols)
                      Positioned(
                        left: (j * (_n + 1) + copy * span - shift) * _cell,
                        top: _cell,
                        width: _n * _cell,
                        height: _n * _cell,
                        child: CustomPaint(
                          painter: _GridPainter(
                            bits: _Raster.instance.get(chars[j], _n),
                            n: _n,
                            lit: lit,
                            round: true,
                            dot: .7,
                          ),
                        ),
                      ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 进度灯珠：一排小圆点，走过的亮起。
class _BeadPainter extends CustomPainter {
  _BeadPainter(this.f, this.lit, this.off);
  final double f;
  final Color lit, off;
  @override
  void paint(Canvas canvas, Size s) {
    const count = 48;
    final step = s.width / count;
    final on = (f * count).floor();
    for (var k = 0; k < count; k++) {
      canvas.drawCircle(
        Offset((k + .5) * step, s.height / 2),
        2.4,
        Paint()
          ..color = k < on
              ? lit
              : k == on
              ? lit.withValues(alpha: .45)
              : off.withValues(alpha: .14),
      );
    }
  }

  @override
  bool shouldRepaint(_BeadPainter old) => old.f != f;
}

// ───────────────────────── 冒险 ─────────────────────────

/// 冒险：播放页是一款像素 RPG。上半屏是由封面颜色生成的像素场景，
/// 歌手是对话框里说话的角色，歌词按逐字时间一个字一个字跳出来；
/// 播放控制是右下角的指令菜单，进度是经验条，第几句就是第几级。
class _Rpg extends StatelessWidget {
  const _Rpg(this.play);
  final _Play play;

  @override
  Widget build(BuildContext context) {
    final h = _art.hue;
    final accent = _hsl(h + 6, .85, .72);
    const ink = Color(0xFFF4F4F4);
    return ColoredBox(
      color: const Color(0xFF000000),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, _statusBar + 8, 16, _homeBar),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: play.index,
              builder: (_, i, _) => Row(
                children: [
                  _PixelText(
                    'LV ${(i + 1).toString().padLeft(2, '0')}',
                    color: accent,
                  ),
                  const Spacer(),
                  const _PixelText(_title, color: ink),
                ],
              ),
            ),
            const SizedBox(height: 10),
            _PixelFrame(
              child: AspectRatio(
                aspectRatio: 64 / 50,
                child: ValueListenableBuilder<Duration>(
                  valueListenable: play.pos,
                  builder: (_, p, _) =>
                      CustomPaint(painter: _ScenePainter(h, play.seconds)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const _PixelText('EXP', color: ink),
                const SizedBox(width: 8),
                Expanded(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: play.pos,
                    builder: (_, p, _) => SizedBox(
                      height: 14,
                      child: CustomPaint(
                        painter: _ExpPainter(play.fraction, accent),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 26),
            Stack(
              clipBehavior: Clip.none,
              children: [
                _PixelFrame(
                  child: Container(
                    width: double.infinity,
                    height: 128,
                    padding: const EdgeInsets.fromLTRB(14, 20, 14, 10),
                    child: ValueListenableBuilder<int>(
                      valueListenable: play.index,
                      builder: (_, i, _) {
                        final line = play.lines[i];
                        return ValueListenableBuilder<double>(
                          valueListenable: play.sung,
                          builder: (_, s, _) {
                            final shown = line.hasWords
                                ? s.ceil()
                                : line.text.length;
                            final done = shown >= line.text.length;
                            return Stack(
                              children: [
                                _PixelText(
                                  line.text,
                                  color: ink,
                                  n: 14,
                                  shown: shown,
                                ),
                                if (done)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: ValueListenableBuilder<Duration>(
                                      valueListenable: play.pos,
                                      builder: (_, p, _) => Opacity(
                                        opacity:
                                            (p.inMilliseconds ~/ 450).isEven
                                            ? 1
                                            : 0,
                                        child: CustomPaint(
                                          size: const Size(12, 8),
                                          painter: _TrianglePainter(
                                            ink,
                                            down: true,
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
                    ),
                  ),
                ),
                Positioned(
                  left: 14,
                  top: -13,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF000000),
                      border: Border.all(color: ink, width: 3),
                    ),
                    child: _PixelText(_artist, color: accent),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: play.pos,
                    builder: (_, p, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PixelText(_clock(p), color: ink.withValues(alpha: .6)),
                        const SizedBox(height: 8),
                        _PixelText(_album, color: ink.withValues(alpha: .4)),
                      ],
                    ),
                  ),
                ),
                _PixelFrame(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 12, 14, 12),
                    child: ValueListenableBuilder<Duration>(
                      valueListenable: play.pos,
                      builder: (_, p, _) {
                        final blink = (p.inMilliseconds ~/ 500).isEven;
                        Widget item(String label, bool on) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 16,
                                child: on && blink
                                    ? CustomPaint(
                                        size: const Size(8, 12),
                                        painter: _TrianglePainter(ink),
                                      )
                                    : null,
                              ),
                              _PixelText(label, color: ink),
                            ],
                          ),
                        );
                        return Row(
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [item('暂停', true), item('上一首', false)],
                            ),
                            const SizedBox(width: 6),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [item('下一首', false), item('队列', false)],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

/// 像素游戏常见的双线白框。
class _PixelFrame extends StatelessWidget {
  const _PixelFrame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xFF000000),
      border: Border.all(color: const Color(0xFFF4F4F4), width: 3),
    ),
    padding: const EdgeInsets.all(3),
    child: Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0x80F4F4F4)),
      ),
      child: child,
    ),
  );
}

class _TrianglePainter extends CustomPainter {
  _TrianglePainter(this.color, {this.down = false});
  final Color color;
  final bool down;
  @override
  void paint(Canvas canvas, Size s) {
    final path = down
        ? (Path()
            ..moveTo(0, 0)
            ..lineTo(s.width, 0)
            ..lineTo(s.width / 2, s.height))
        : (Path()
            ..moveTo(0, 0)
            ..lineTo(s.width, s.height / 2)
            ..lineTo(0, s.height));
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrianglePainter old) => old.color != color;
}

/// 经验条：一格一格的方块。
class _ExpPainter extends CustomPainter {
  _ExpPainter(this.f, this.accent);
  final double f;
  final Color accent;
  @override
  void paint(Canvas canvas, Size s) {
    const count = 28;
    const gap = 2.0;
    final w = (s.width - gap * (count - 1)) / count;
    final on = (f * count).ceil();
    for (var k = 0; k < count; k++) {
      final r = Rect.fromLTWH(k * (w + gap), 0, w, s.height);
      if (k < on) {
        canvas.drawRect(r, Paint()..color = accent);
      } else {
        canvas.drawRect(
          r.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0x40FFFFFF),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ExpPainter old) => old.f != f;
}

/// 像素场景：64×44 格，色带抖动的晚霞、落日、海面倒影，月台上站着一个围着围巾的小人。
/// 颜色全部由封面色相推出；正式版改为把封面缩成像素图再配同样的元素。
class _ScenePainter extends CustomPainter {
  _ScenePainter(this.hue, this.t);
  final double hue, t;

  static const _w = 64, _h = 50, _horizon = 30;

  @override
  void paint(Canvas canvas, Size s) {
    final cell = s.width / _w;
    final sky = [
      _hsl(hue - 10, .5, .16),
      _hsl(hue - 4, .55, .26),
      _hsl(hue + 4, .62, .4),
      _hsl(hue + 12, .74, .56),
      _hsl(hue + 20, .86, .7),
    ];
    final sea = [_hsl(hue, .4, .16), _hsl(hue, .36, .11)];
    final sun = _hsl(hue + 22, .95, .86);
    final paints = <Color, List<Offset>>{};
    void put(int x, int y, Color c) =>
        (paints[c] ??= []).add(Offset((x + .5) * cell, (y + .5) * cell));

    for (var y = 0; y < _h; y++) {
      for (var x = 0; x < _w; x++) {
        if (y < _horizon) {
          // 五条色带，交界处用棋盘格抖动过渡。
          final band = y / _horizon * sky.length;
          var b = band.floor();
          if (band - b > .7 && (x + y).isEven) b++;
          var c = sky[b.clamp(0, sky.length - 1)];
          final dx = x - 32 + .5, dy = y - _horizon + .5;
          if (dx * dx + dy * dy < 100) c = sun;
          put(x, y, c);
        } else {
          put(x, y, (y - _horizon) > 8 ? sea[1] : sea[0]);
        }
      }
    }
    // 倒影：越往下越短，随时间左右闪动。
    for (var k = 0; k < 6; k++) {
      final y = _horizon + 1 + k * 2;
      final half = 9 - k * 1.4;
      final shift = (math.sin(t * 2 + k) * 1.5).round();
      for (var x = (32 - half).round(); x < (32 + half).round(); x++) {
        if ((x + k).isEven || k < 2) {
          put(x + shift, y, sun.withValues(alpha: .75 - k * .1));
        }
      }
    }
    // 星星。
    const stars = [(6, 3), (15, 7), (27, 2), (44, 5), (55, 9), (60, 2)];
    for (final (x, y) in stars) {
      if (((t * 1.5).floor() + x).isEven) put(x, y, const Color(0xFFFFFFFF));
    }
    // 前景（月台、站牌、小人）整体下移，让它站在海平线以下。
    void fg(int x, int y, Color c) => put(x, y + 6, c);
    // 左侧月台与站牌。
    final deck = _hsl(hue, .12, .28);
    final edge = _hsl(hue, .1, .62);
    for (var y = 34; y < _h - 6; y++) {
      for (var x = 0; x < 24; x++) {
        fg(x, y, y == 34 ? edge : deck);
      }
    }
    for (var y = 22; y < 34; y++) {
      fg(20, y, edge);
    }
    for (var y = 20; y < 24; y++) {
      for (var x = 15; x < 26; x++) {
        fg(x, y, const Color(0xFFE8E6EE));
      }
    }
    // 站在月台上的小人，围巾是强调色，随风摆动。
    final body = _hsl(hue, .3, .07);
    for (final (x, y) in const [
      (9, 27),
      (10, 27),
      (9, 28),
      (10, 28),
      (9, 30),
      (10, 30),
      (8, 31),
      (9, 31),
      (10, 31),
      (11, 31),
      (9, 32),
      (10, 32),
      (9, 33),
      (10, 33),
    ]) {
      fg(x, y, body);
    }
    final scarf = _hsl(hue + 14, .9, .66);
    final flutter = (t * 3).floor().isEven ? 0 : 1;
    for (final (x, y) in [(9, 29), (10, 29), (11, 29), (12, 29 + flutter)]) {
      fg(x, y, scarf);
    }

    final p = Paint()
      ..strokeWidth = cell + .4
      ..strokeCap = StrokeCap.square;
    paints.forEach(
      (c, pts) => canvas.drawPoints(ui.PointMode.points, pts, p..color = c),
    );
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.t != t || old.hue != hue;
}
