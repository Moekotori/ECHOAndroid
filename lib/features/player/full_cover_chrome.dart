import 'package:material_ui/material_ui.dart';

import '../../design/bit_perfect.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../settings/output_info.dart';
import 'player_options.dart';
import 'cover_lyric_caption.dart';
import 'signal_path.dart';
import 'signal_path_sheet.dart';

/// 「全屏封面」样式封面页上的文字阴影：字压在封面上也读得清。
const fullCoverShadow = [
  Shadow(color: Color(0xA3000000), offset: Offset(0, 2), blurRadius: 12),
];

/// 封面页标题上方的三行歌词：上一句、当前句、下一句，当前句左侧一道短竖线。
/// 换句时三行一起上移一格，最多滚动一格，跳得远就直接换。点它翻到歌词页。
class FullCoverLyricsPreview extends StatefulWidget {
  const FullCoverLyricsPreview({
    super.key,
    required this.lines,
    required this.clock,
    required this.onTap,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final VoidCallback onTap;

  /// 每行高度，三行加上下留白即整块高度。
  static const row = 22.0;
  static const height = row * 3 + 12;

  @override
  State<FullCoverLyricsPreview> createState() => _FullCoverLyricsPreviewState();
}

class _FullCoverLyricsPreviewState extends State<FullCoverLyricsPreview>
    with SingleTickerProviderStateMixin {
  /// 视口相对当前行的偏移，换句瞬间为 ∓1（还停在上一行），滚到 0。
  late final _travel = AnimationController.unbounded(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late int _slot = widget.clock.value;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_follow);
  }

  @override
  void didUpdateWidget(FullCoverLyricsPreview old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_follow);
      widget.clock.addListener(_follow);
      _travel.value = 0;
      _slot = widget.clock.value;
    }
  }

  void _follow() {
    final next = widget.clock.value;
    if (next == _slot) return;
    final step = next - _slot;
    // 视口停在 _slot + _travel；换行时保持视口不动，再滚到新行。
    final from = _travel.value - step;
    setState(() => _slot = next);
    if (from.abs() > 1.05 || Motion.reduced(context)) {
      _travel.value = 0;
      return;
    }
    _travel
      ..value = from
      ..animateTo(0, curve: Motion.emphasized);
  }

  @override
  void dispose() {
    widget.clock.removeListener(_follow);
    _travel.dispose();
    super.dispose();
  }

  String? _text(int i) {
    if (i < 0 || i >= widget.lines.length) return null;
    final text = widget.lines[i].text.trim();
    return text.isEmpty ? null : text;
  }

  @override
  Widget build(BuildContext context) {
    const row = FullCoverLyricsPreview.row;
    const style = TextStyle(
      fontSize: 15,
      height: 20 / 15,
      fontWeight: FontWeight.w500,
      color: Colors.white,
      shadows: fullCoverShadow,
    );
    final singing = _text(_slot) != null;
    final preview = ClipRect(
      child: AnimatedBuilder(
        animation: _travel,
        builder: (context, _) => Stack(
          clipBehavior: Clip.none,
          children: [
            if (singing)
              const PositionedDirectional(
                start: 0,
                top: row * 1.5 - 5,
                child: SizedBox(
                  width: 2,
                  height: 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.all(Radius.circular(1)),
                    ),
                  ),
                ),
              ),
            for (var i = _slot - 2; i <= _slot + 2; i++)
              if (_text(i) case final text?)
                _row(text, i - _slot - _travel.value, singing, style),
          ],
        ),
      ),
    );
    return Pressable(
      scale: .98,
      semanticLabel: context.l10n.lyrics,
      onTap: widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          height: row * 3,
          width: double.infinity,
          child: singing
              ? CoverLyricCaption(
                  line: widget.lines[_slot],
                  clock: widget.clock,
                  inset: 10,
                  style: style,
                  compact: preview,
                )
              : preview,
        ),
      ),
    );
  }

  Widget _row(String text, double relative, bool singing, TextStyle style) {
    const row = FullCoverLyricsPreview.row;
    final distance = relative.abs();
    final emphasis = singing ? (1 - distance).clamp(0.0, 1.0) : 0.0;
    final fade = (2 - distance).clamp(0.0, 1.0);
    final scale = .94 + .06 * emphasis;
    return Positioned(
      left: 0,
      right: 0,
      top: (relative + 1) * row,
      height: row,
      child: Opacity(
        opacity: fade * (.76 + .24 * emphasis),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 10),
          child: Transform.scale(
            scale: scale,
            alignment: AlignmentDirectional.centerStart,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                text,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 进度条下方居中的格式，例如 `MP3 · 44.1kHz`、`FLAC · 24/96`。
String? fullCoverFormat(SignalInputs i) {
  final q = i.quality;
  final rate = i.sampleRateHz;
  final spec = switch (q.tier) {
    QualityTier.hiRes || QualityTier.dsd => q.spec,
    _ when rate != null && rate > 0 => '${sampleRateKhz(rate)}kHz',
    QualityTier.lossy => q.spec,
    QualityTier.lossless => '',
  };
  final codec = q.tier == QualityTier.dsd ? '' : q.codec;
  final parts = [codec, spec].where((p) => p.isNotEmpty);
  return parts.isEmpty ? null : parts.join(' · ');
}

/// 顶栏的信号路径按钮：一颗星，颜色表示声音经过的路线。
/// Bit-Perfect 为金，DSD 直通为紫，重采样为蓝，其余本机输出为青。
class FullCoverSignalButton extends StatelessWidget {
  const FullCoverSignalButton({
    super.key,
    required this.options,
    required this.track,
  });

  final PlayerOptions options;
  final Track? track;

  @override
  Widget build(BuildContext context) {
    final track = this.track;
    final verdict = track == null
        ? null
        : signalVerdict(signalInputsOf(context, options, track));
    final tone = switch (verdict) {
      null => null,
      SignalVerdict.streaming => Colors.white,
      SignalVerdict.bitPerfect => BitPerfectBadge.gold,
      final v when v.pure => const Color(0xFFB394EE),
      SignalVerdict.upsampled => const Color(0xFF89AFFF),
      _ => const Color(0xFF8BC6AC),
    };
    return Pressable(
      scale: .84,
      semanticLabel: context.l10n.openSignalPath,
      onTap: () => showSignalPath(context, options),
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 200)),
            child: CustomPaint(
              key: ValueKey(tone),
              size: const Size.square(26),
              painter: _SparklePainter(
                tone ?? Colors.white,
                live: tone != null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SparklePainter extends CustomPainter {
  const _SparklePainter(this.color, {required this.live});

  final Color color;
  final bool live;

  static Path _star() => Path()
    ..moveTo(11.25, 3.3)
    ..quadraticBezierTo(12, 1.4, 12.75, 3.3)
    ..cubicTo(14.3, 7.8, 16.2, 9.7, 20.7, 11.25)
    ..quadraticBezierTo(22.6, 12, 20.7, 12.75)
    ..cubicTo(16.2, 14.3, 14.3, 16.2, 12.75, 20.7)
    ..quadraticBezierTo(12, 22.6, 11.25, 20.7)
    ..cubicTo(9.7, 16.2, 7.8, 14.3, 3.3, 12.75)
    ..quadraticBezierTo(1.4, 12, 3.3, 11.25)
    ..cubicTo(7.8, 9.7, 9.7, 7.8, 11.25, 3.3)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final paint = Paint()..color = color;
    if (!live) {
      canvas.drawPath(
        _star(),
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }
    canvas
      ..save()
      ..translate(.9, 2.9)
      ..scale(.84)
      ..drawPath(_star(), paint)
      ..restore();
    final small = Path()
      ..moveTo(20, 1.6)
      ..cubicTo(20.5, 3.1, 21, 3.6, 22.5, 4)
      ..cubicTo(21, 4.4, 20.5, 4.9, 20, 6.4)
      ..cubicTo(19.5, 4.9, 19, 4.4, 17.5, 4)
      ..cubicTo(19, 3.6, 19.5, 3.1, 20, 1.6)
      ..close();
    canvas
      ..drawPath(small, Paint()..color = color.withValues(alpha: .9))
      ..drawCircle(
        const Offset(3.2, 20),
        .7,
        Paint()..color = color.withValues(alpha: .45),
      );
  }

  @override
  bool shouldRepaint(_SparklePainter old) =>
      old.color != color || old.live != live;
}
