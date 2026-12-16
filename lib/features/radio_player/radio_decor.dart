import 'package:material_ui/material_ui.dart';

const radioSerif = 'EchoRadioSerif';
const radioSans = 'EchoSleeve';

/// 旧版的整段调频刻度，指针使用当前电台的频率。
class RadioBandScale extends StatelessWidget {
  const RadioBandScale({
    super.key,
    required this.frequency,
    required this.accent,
    required this.labelColor,
  });

  final double frequency;
  final Color accent, labelColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    width: double.infinity,
    child: CustomPaint(painter: _BandPainter(frequency, accent, labelColor)),
  );
}

class _BandPainter extends CustomPainter {
  const _BandPainter(this.frequency, this.accent, this.labelColor);

  final double frequency;
  final Color accent, labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    final left = size.width * .025;
    final span = size.width - left * 2;
    double at(double value) => left + span * (value - 87.5) / 20.5;
    final tick = Paint()..strokeWidth = .75;
    for (var value = 87.5; value <= 108; value += .5) {
      final x = at(value);
      final major = value % 4 == 0;
      final half = major ? 19.0 : (value % 2 == 0 ? 11.0 : 6.0);
      tick.color = accent.withValues(alpha: major ? .92 : .52);
      canvas.drawLine(Offset(x, 21 - half), Offset(x, 21 + half), tick);
    }
    final x = at(frequency.clamp(87.5, 108.0));
    canvas.drawLine(
      Offset(x, 1),
      Offset(x, 42),
      Paint()
        ..color = accent
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    for (var value = 88; value <= 108; value += 4) {
      final label = TextPainter(
        text: TextSpan(
          text: '$value',
          style: TextStyle(
            fontFamily: radioSans,
            fontSize: 11,
            color: labelColor,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (at(value.toDouble()) - label.width / 2).clamp(0.0, size.width);
      label.paint(canvas, Offset(x, 46));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_BandPainter old) =>
      old.frequency != frequency ||
      old.accent != accent ||
      old.labelColor != labelColor;
}

/// 旧版节目区的波形插图。
class RadioProgramWave extends StatelessWidget {
  const RadioProgramWave({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 54,
      width: double.infinity,
      child: CustomPaint(painter: _ProgramWavePainter(color)),
    ),
  );
}

class _ProgramWavePainter extends CustomPainter {
  const _ProgramWavePainter(this.color);

  final Color color;
  static const heights = [
    .03,
    .04,
    .07,
    .04,
    .08,
    .16,
    .1,
    .26,
    .16,
    .1,
    .32,
    .25,
    .48,
    .26,
    .37,
    .68,
    .44,
    .28,
    .57,
    .4,
    .52,
    .92,
    .77,
    1.0,
    .86,
    .62,
    .45,
    .26,
    .5,
    .38,
    .24,
    .4,
    .29,
    .21,
    .16,
    .28,
    .18,
    .14,
    .08,
    .1,
    .06,
    .04,
    .03,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    final stroke = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1;
    for (final (i, height) in heights.indexed) {
      final x = 3 + (size.width - 6) * i / (heights.length - 1);
      final half = height * size.height * .47;
      canvas.drawLine(
        Offset(x, middle - half),
        Offset(x, middle + half),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_ProgramWavePainter old) => old.color != color;
}

/// 连接状况：四格，直播和暂停时满格，调谐时一格，出错时全暗。
class RadioSignalBars extends StatelessWidget {
  const RadioSignalBars({
    super.key,
    required this.level,
    required this.color,
    required this.dim,
  });
  final int level;
  final Color color, dim;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (var i = 0; i < 4; i++)
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: EdgeInsets.only(left: i == 0 ? 0 : 2.5),
          width: 3,
          height: 4.0 + i * 3,
          decoration: BoxDecoration(
            color: i < level ? color : dim,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
    ],
  );
}

/// 24 小时制的「时:分」。
String clockTime(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
