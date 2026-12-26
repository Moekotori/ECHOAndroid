import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import 'band_directory.dart';
import 'band_labels.dart';

/// The role is also present in the row text. Don't repeat it for screen readers.
class BandMemberIcon extends StatelessWidget {
  const BandMemberIcon({
    super.key,
    required this.member,
    this.highlight = false,
  });
  final BandMember member;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = highlight ? c.bg : c.fg2;
    final role = bandRoleKey(member)?.split(' / ').first;
    final glyph = switch (role) {
      '主唱' || '演唱' || '说唱' => Icons.mic_none_rounded,
      '钢琴' || '键盘' => Icons.piano_outlined,
      '制作' => Icons.tune_rounded,
      '作曲' => Icons.music_note_outlined,
      '舞蹈' => Icons.directions_run_rounded,
      _ => null,
    };
    return ExcludeSemantics(
      child: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: highlight ? c.fg : c.surfaceHigh,
        ),
        child: switch (role) {
          '吉他' || '贝斯' || '鼓' => CustomPaint(
            size: const Size.square(22),
            painter: _Instrument(role!, ink),
          ),
          _ when glyph != null => Icon(glyph, color: ink, size: 22),
          _ => Text(
            member.name.characters.take(1).toString().toUpperCase(),
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: ink,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        },
      ),
    );
  }
}

/// Thin outline glyphs for instruments absent from the Material icon set.
class _Instrument extends CustomPainter {
  const _Instrument(this.role, this.color);
  final String role;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (role == '鼓') {
      canvas.drawOval(const Rect.fromLTWH(2.5, 7, 19, 8), pen);
      canvas.drawPath(
        Path()
          ..moveTo(2.5, 11)
          ..lineTo(2.5, 17)
          ..cubicTo(2.5, 22.5, 21.5, 22.5, 21.5, 17)
          ..lineTo(21.5, 11)
          ..moveTo(8, 15)
          ..lineTo(8, 20)
          ..moveTo(16, 15)
          ..lineTo(16, 20)
          ..moveTo(4, 2.5)
          ..lineTo(10, 11)
          ..moveTo(20, 2.5)
          ..lineTo(14, 11),
        pen,
      );
      return;
    }
    final bass = role == '贝斯';
    canvas.drawPath(
      Path()
        ..moveTo(13.5, 8)
        ..quadraticBezierTo(10, bass ? 5 : 7, 8.5, 10)
        ..quadraticBezierTo(8, 11.5, 6, 12)
        ..cubicTo(-2, 13.5, 10.5, 26, 12, 18)
        ..quadraticBezierTo(12.5, 16, 14, 15.5)
        ..quadraticBezierTo(17, 14, 16, 10.5)
        ..moveTo(6, 15.5)
        ..lineTo(8.5, 18)
        ..moveTo(10.5, 13.5)
        ..lineTo(20.5, 3.5),
      pen,
    );
    if (bass) {
      canvas.drawLine(const Offset(9, 12), const Offset(12, 15), pen);
    } else {
      canvas.drawCircle(const Offset(10.5, 13.5), 1.2, pen);
    }
    canvas.drawLine(
      const Offset(18.5, 5.5),
      const Offset(21, 3),
      pen..strokeWidth = 3.6,
    );
  }

  @override
  bool shouldRepaint(_Instrument old) => old.role != role || old.color != color;
}
