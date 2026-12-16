import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_crossfade.dart';
import '../../design/motion.dart';
import '../library/track.dart';

/// 「字排海报」封面页：报头、撑满版心的大字标题、竖排署名，
/// 底下一条图像带放曲序、艺人、专辑和双色封面。
///
/// 颜色取自外层 [EchoColors]：bg 是纸，fg 是墨，accent 是专色。
class PosterArtwork extends StatelessWidget {
  const PosterArtwork({super.key, required this.track, required this.title});

  final Track track;
  final String title;

  static const _mastHeight = 40.0, _bandGap = 12.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final w = bounds.maxWidth, h = bounds.maxHeight;
      final mast = h >= 330;
      final cover = math.min(172.0, math.min(w * .46, h * .38));
      final parts = PosterTitleParts.of(title);
      final titleRoom = math.max(
        48.0,
        h -
            (mast ? _mastHeight : 0) -
            cover -
            _bandGap -
            (parts.sub.isEmpty ? 0 : 28),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mast) SizedBox(height: _mastHeight, child: _Masthead(track)),
          Flexible(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _PosterTitle(
                    key: ValueKey(title),
                    parts: parts,
                    maxHeight: titleRoom,
                  ),
                ),
                const SizedBox(width: 6),
                _VerticalCredit(track),
              ],
            ),
          ),
          const SizedBox(height: _bandGap),
          SizedBox(
            height: cover,
            child: _Band(track: track, cover: cover),
          ),
        ],
      );
    },
  );
}

/// 标题拆成主标题各行和副标题：日文标题后的「- Sayonara」、括号里的「TV Size」
/// 另起一行用衬线斜体；主标题按字数或单词分行。
@immutable
class PosterTitleParts {
  const PosterTitleParts(this.lines, this.sub, {this.cjk});

  final List<String> lines;
  final String sub;

  /// 中日文主标题逐字拆开；排版时按版面挑每行几个字，让字号最大。
  final List<String>? cjk;

  /// 把逐字的标题按每行 [n] 字分行，孤字并回上一行。
  static List<String> chunk(List<String> chars, int n) {
    final lines = <String>[
      for (var i = 0; i < chars.length; i += n)
        chars.sublist(i, math.min(i + n, chars.length)).join(),
    ];
    if (lines.length > 1 && lines.last.characters.length == 1) {
      final last = lines.removeLast();
      lines[lines.length - 1] += last;
    }
    return lines;
  }

  static final _cjk = RegExp(r'[぀-ヿ㐀-鿿＀-￯]');
  static bool isCjk(String text) => _cjk.hasMatch(text);

  factory PosterTitleParts.of(String raw) {
    var main = raw.trim(), sub = '';
    final dash = RegExp(r'^(.+?)\s*[-–—]\s*(.+)$').firstMatch(main);
    if (dash != null && isCjk(dash[1]!) && !isCjk(dash[2]!)) {
      main = dash[1]!;
      sub = dash[2]!;
    }
    final paren = RegExp(r'^(.+?)\s*[（(](.+)[)）]\s*$').firstMatch(main);
    if (paren != null) {
      main = paren[1]!;
      if (sub.isEmpty) sub = paren[2]!;
    }
    if (main.isEmpty) return PosterTitleParts([raw], '');
    if (isCjk(main)) {
      final chars = main.replaceAll(RegExp(r'\s+'), '').characters.toList();
      final n = chars.length <= 4
          ? chars.length
          : chars.length <= 8
          ? (chars.length / 2).ceil()
          : 4;
      final lines = chunk(chars, n);
      return PosterTitleParts(lines.take(4).toList(), sub, cjk: chars);
    }
    final words = main
        .toUpperCase()
        .split(RegExp(r'\s+|(?<=/)'))
        .where((w) => w.isNotEmpty);
    final lines = <String>[];
    for (final word in words) {
      if (lines.isNotEmpty && lines.last.length + word.length < 7) {
        lines[lines.length - 1] = '${lines.last} $word';
      } else {
        lines.add(word);
      }
    }
    // 单个长词带连字符时从连字符断开，两行都能放大。
    if (lines.length == 1 &&
        lines.first.contains('-') &&
        lines.first.length > 5) {
      final cut = lines.first.indexOf('-');
      final head = lines.first.substring(0, cut);
      final tail = lines.first.substring(cut + 1);
      if (head.isNotEmpty && tail.isNotEmpty) {
        lines
          ..clear()
          ..addAll(['$head–', tail]);
      }
    }
    // 太多行时把尾部并成一行，交给字号缩放。
    if (lines.length > 4) {
      final tail = lines.sublist(3).join(' ');
      lines
        ..removeRange(3, lines.length)
        ..add(tail);
    }
    return PosterTitleParts(lines, sub);
  }
}

class _PosterTitle extends StatelessWidget {
  const _PosterTitle({super.key, required this.parts, required this.maxHeight});

  final PosterTitleParts parts;
  final double maxHeight;

  static const _latinHeight = .92, _cjkHeight = 1.04;

  TextStyle _style(String line, double size, Color color) =>
      PosterTitleParts.isCjk(line)
      ? TextStyle(
          fontSize: size,
          height: _cjkHeight,
          fontWeight: FontWeight.w900,
          letterSpacing: -size * .04,
          color: color,
        )
      : TextStyle(
          fontFamily: 'EchoPoster',
          fontFamilyFallback: const ['EchoUiSC'],
          fontSize: size,
          height: _latinHeight,
          color: color,
        );

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        // 每行先撑满版宽，再整体缩到放得下；返回各行字号和平均字号。
        (List<double>, double) fit(List<String> lines) {
          final cjk = parts.cjk != null;
          final maxLine = lines.length == 1 || cjk ? 150.0 : 118.0;
          final sizes = [
            for (final line in lines)
              () {
                final probe = TextPainter(
                  text: TextSpan(text: line, style: _style(line, 100, c.fg)),
                  textDirection: direction,
                  maxLines: 1,
                )..layout();
                final size = 100 * width / math.max(1.0, probe.width);
                probe.dispose();
                return math.min(maxLine, size);
              }(),
          ];
          var total = 0.0;
          for (var i = 0; i < sizes.length; i++) {
            total +=
                sizes[i] *
                (PosterTitleParts.isCjk(lines[i]) ? _cjkHeight : _latinHeight);
          }
          // 留一点余量：实际行高会比字号乘行距多出零点几像素。
          final k = math.min(1.0, maxHeight * .97 / math.max(1.0, total));
          final scaled = [for (final size in sizes) math.max(14.0, size * k)];
          return (scaled, scaled.reduce((a, b) => a + b) / scaled.length);
        }

        var lines = parts.lines;
        var (sizes, _) = fit(lines);
        if (parts.cjk case final chars? when chars.length > 1) {
          // 先看各种分法能到多大字号；字号不输最大值一成的分法里，挑把版面填得最满的。
          final options = [
            for (var n = chars.length; n >= 1; n--)
              if (PosterTitleParts.chunk(chars, n) case final candidate
                  when candidate.length <= 4)
                (candidate, fit(candidate)),
          ];
          final top = options.fold(0.0, (m, o) => math.max(m, o.$2.$2));
          var filled = -1.0;
          for (final (candidate, (s, mean)) in options) {
            if (mean < top * .9) continue;
            final height = s.reduce((a, b) => a + b);
            if (height > filled + 1) {
              filled = height;
              lines = candidate;
              sizes = s;
            }
          }
        }
        final last = lines.length - 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < lines.length; i++)
              _RiseIn(
                delay: Duration(milliseconds: 90 * i),
                child: Text(
                  lines[i],
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  textScaler: TextScaler.noScaling,
                  style: _style(
                    lines[i],
                    sizes[i],
                    i == last && last > 0 ? (c.accent ?? c.fg) : c.fg,
                  ),
                ),
              ),
            if (parts.sub.isNotEmpty)
              _RiseIn(
                delay: Duration(milliseconds: 90 * lines.length),
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    parts.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'EchoSleeveSerif',
                      fontStyle: FontStyle.italic,
                      fontSize: 19,
                      height: 1.2,
                      color: c.fg,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 换歌时标题逐行从下方升起。
class _RiseIn extends StatefulWidget {
  const _RiseIn({required this.delay, required this.child});

  final Duration delay;
  final Widget child;

  @override
  State<_RiseIn> createState() => _RiseInState();
}

class _RiseInState extends State<_RiseIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this);
  late final _curve = CurvedAnimation(parent: _c, curve: Motion.emphasized);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.value > 0) return;
    final run = Motion.of(context, const Duration(milliseconds: 620));
    if (run == Duration.zero) {
      _c.value = 1;
      return;
    }
    _c.duration = run;
    Future<void>.delayed(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _curve,
    child: widget.child,
    builder: (context, child) => Opacity(
      opacity: _curve.value.clamp(0, 1),
      child: FractionalTranslation(
        translation: Offset(0, .35 * (1 - _curve.value)),
        child: child,
      ),
    ),
  );
}

TextStyle _mono(Color color, {double size = 9, double spacing = 1.4}) =>
    TextStyle(
      fontFamily: 'EchoMono',
      fontWeight: FontWeight.w500,
      fontSize: size,
      letterSpacing: spacing,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

String _tierLabel(AudioQuality quality) => switch (quality.tier) {
  QualityTier.hiRes => 'HI-RES LOSSLESS',
  QualityTier.dsd => 'DSD · DIRECT STREAM',
  QualityTier.lossless => 'LOSSLESS',
  QualityTier.lossy => quality.codec.toUpperCase(),
};

class _Masthead extends StatelessWidget {
  const _Masthead(this.track);

  final Track track;

  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final number = track.trackNumber;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text.rich(
              TextSpan(
                text: 'ECHO',
                children: [
                  TextSpan(
                    text: '.',
                    style: TextStyle(color: (c.accent ?? c.fg)),
                  ),
                ],
              ),
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontFamily: 'EchoPoster',
                fontSize: 15,
                height: 1,
                letterSpacing: 1.2,
                color: c.fg,
              ),
            ),
            Expanded(
              child: Text(
                'NOW PLAYING',
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: _mono(c.fg, size: 9.5),
              ),
            ),
            Text(
              number == null
                  ? track.quality.codec.toUpperCase()
                  : 'NO. ${two(number)}',
              textScaler: TextScaler.noScaling,
              style: _mono(c.fg, size: 9.5),
            ),
          ],
        ),
        Container(
          height: 2,
          margin: const EdgeInsets.only(top: 5, bottom: 3),
          color: c.fg,
        ),
        Row(
          children: [
            Text(
              '${now.year}.${two(now.month)}.${two(now.day)} · ${_days[now.weekday - 1]}',
              textScaler: TextScaler.noScaling,
              style: _mono(c.fg2, spacing: 1),
            ),
            const Spacer(),
            Text(
              _tierLabel(track.quality),
              textScaler: TextScaler.noScaling,
              style: _mono(c.fg2, spacing: 1),
            ),
          ],
        ),
      ],
    );
  }
}

/// 标题右侧竖排的「艺人 —— 年份」。
class _VerticalCredit extends StatelessWidget {
  const _VerticalCredit(this.track);

  final Track track;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = _mono(c.fg, spacing: 2);
    // 文字单独转向，细线是竖直的色条：竖排撑满整列高度。
    Widget turned(String text) => RotatedBox(
      quarterTurns: 1,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: style,
      ),
    );
    return SizedBox(
      width: 12,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            // 署名最多占六成高度，余下都留给细线。
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .6),
              child: turned(track.artist.toUpperCase()),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Container(width: 1, color: c.fg.withValues(alpha: .5)),
            ),
            if (track.year case final year?) ...[
              const SizedBox(height: 10),
              turned('$year'),
            ],
          ],
        ),
      ),
    );
  }
}

/// 图像带：左边描边大曲序、艺人和专辑，右边双色封面贴一张格式标签。
class _Band extends StatelessWidget {
  const _Band({required this.track, required this.cover});

  final Track track;
  final double cover;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final number = track.trackNumber;
    final albumLine = [
      if (track.album.isNotEmpty && track.album != track.title) track.album,
      if (track.year case final year?) '$year',
    ].join(' · ');
    final numberSize = math.min(112.0, cover * .66);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (number != null && cover >= 120)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.bottomStart,
                    child: Text(
                      number.toString().padLeft(2, '0'),
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: 'EchoPoster',
                        fontSize: numberSize,
                        height: .9,
                        foreground: Paint()
                          ..style = PaintingStyle.stroke
                          ..strokeWidth = 1.6
                          ..color = c.fg,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                track.artist,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'EchoOutfit',
                  fontFamilyFallback: const ['EchoUiSC'],
                  fontSize: 19,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
              if (albumLine.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    albumLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'EchoSleeveSerif',
                      fontStyle: FontStyle.italic,
                      fontSize: 15,
                      height: 1.25,
                      color: c.fg2,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        SizedBox.square(
          dimension: cover,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              PosterDuotone(cover: track.cover),
              PositionedDirectional(
                start: -8,
                bottom: 12,
                child: _FormatTag(track.quality),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FormatTag extends StatelessWidget {
  const _FormatTag(this.quality);

  final AudioQuality quality;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final codec = quality.mqa ? 'MQA' : quality.codec.toUpperCase();
    final spec = quality.spec;
    final style = _mono(c.bg, spacing: 1.3);
    return ColoredBox(
      color: c.fg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 5, 7, 4),
        child: Text.rich(
          TextSpan(
            text: codec,
            children: [
              if (spec.isNotEmpty && spec != codec) ...[
                TextSpan(
                  text: '  ■  ',
                  style: style.copyWith(color: (c.accent ?? c.fg), fontSize: 7),
                ),
                TextSpan(text: spec),
              ],
            ],
          ),
          textScaler: TextScaler.noScaling,
          style: style,
        ),
      ),
    );
  }
}

/// 封面按亮度映射到墨、专色、纸三色，再压一层印刷网点。
class PosterDuotone extends StatelessWidget {
  const PosterDuotone({super.key, required this.cover});

  final CoverArt cover;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.fg, paper = c.bg;
    // 映射前先转灰并拉开反差，避免暗封面整片糊成墨色。
    const gray = ColorFilter.matrix([
      .375, .7375, .1375, 0, -25.5, //
      .375, .7375, .1375, 0, -25.5, //
      .375, .7375, .1375, 0, -25.5, //
      0, 0, 0, 1, 0, //
    ]);
    List<double> row(double from, double to, int channel) => [
      for (var i = 0; i < 4; i++) i == channel ? to - from : 0.0,
      from * 255,
    ];
    final tone = ColorFilter.matrix([
      ...row(ink.r, paper.r, 0),
      ...row(ink.g, paper.g, 1),
      ...row(ink.b, paper.b, 2),
      0, 0, 0, 1, 0, //
    ]);
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColorFiltered(
            colorFilter: tone,
            child: ColorFiltered(
              // 叠加：灰度的暗部留黑、亮部留白，中间调变成专色。
              colorFilter: ColorFilter.mode(
                (c.accent ?? c.fg),
                BlendMode.overlay,
              ),
              child: ColorFiltered(
                colorFilter: gray,
                child: CoverCrossfade(
                  cover: cover,
                  duration: const Duration(milliseconds: 420),
                  builder: (context, art) =>
                      CoverImage(art, radius: 0, border: false),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: CustomPaint(painter: _Dots(ink.withValues(alpha: .08))),
          ),
        ],
      ),
    );
  }
}

class _Dots extends CustomPainter {
  _Dots(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final points = <Offset>[];
    var row = 0;
    for (var y = 1.0; y < size.height; y += 4, row++) {
      for (var x = row.isOdd ? 3.0 : 1.0; x < size.width; x += 4) {
        points.add(Offset(x, y));
      }
    }
    canvas.drawPoints(
      PointMode.points,
      points,
      Paint()
        ..color = color
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Dots old) => old.color != color;
}
