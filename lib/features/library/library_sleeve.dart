import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../lyrics/ai_lyrics_art.dart';

/// A miniature print of the station on the sleeve of the collection.
class LibrarySleeve extends StatelessWidget {
  const LibrarySleeve({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: SizedBox(
        width: 112,
        height: 92,
        child: Transform.rotate(
          angle: -.105,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              const Positioned(
                right: 1,
                child: CustomPaint(size: Size.square(76), painter: _Record()),
              ),
              Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x42000017),
                      blurRadius: 10,
                      offset: Offset(1, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FittedBox(
                        alignment: const Alignment(.88, 0),
                        fit: BoxFit.cover,
                        child: CustomPaint(
                          painter: LyricStationArt(
                            daylight: !EchoColors.of(context).isDark,
                          ),
                          size: const Size(360, 178),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: const Color(0x55ffffff),
                            width: .65,
                          ),
                        ),
                      ),
                    ],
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

class _Record extends CustomPainter {
  const _Record();

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.width / 2;
    final center = Offset(radius, radius);
    final brush = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0xff141322),
          Color(0xff474554),
          Color(0xff171620),
          Color(0xff10101c),
          Color(0xff13131c),
          Color(0xff69667b),
          Color(0xff181825),
          Color(0xff141322),
        ],
        stops: [0, .16, .22, .4, .74, .84, .91, 1],
      ).createShader(Offset.zero & size);
    canvas.drawCircle(center, radius, brush);
    brush
      ..style = PaintingStyle.stroke
      ..strokeWidth = .5
      ..shader = null
      ..color = const Color(0x39f8f8ff);
    for (double r = 15; r < radius; r += 2) {
      canvas.drawCircle(center, r, brush);
    }
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - .5),
      -math.pi / 2,
      math.pi,
      false,
      brush..color = const Color(0x61e2deff),
    );
    canvas.drawCircle(
      center,
      13.5,
      brush
        ..style = PaintingStyle.fill
        ..color = const Color(0xffefb08b),
    );
    canvas.drawCircle(center, 2, brush..color = const Color(0xff272548));
  }

  @override
  bool shouldRepaint(_Record oldDelegate) => false;
}
