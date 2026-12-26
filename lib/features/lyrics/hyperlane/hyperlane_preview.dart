import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../preview/sample_catbot_signal.dart';
import '../lyrics_font.dart';
import 'hyperlane_art.dart';
import 'hyperlane_backdrop.dart';
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';
import 'hyperlane_spectrum.dart';

/// 画廊只取样例信号的一个切片。四张卡片都不启动音频订阅和独立视觉时钟。
class HyperlanePreview extends StatefulWidget {
  const HyperlanePreview({
    super.key,
    required this.look,
    required this.cover,
    required this.lines,
    required this.line,
  });

  final HyperlaneLook look;
  final CoverArt cover;
  final List<String> lines;
  final ValueNotifier<int> line;

  @override
  State<HyperlanePreview> createState() => _HyperlanePreviewState();
}

class _HyperlanePreviewState extends State<HyperlanePreview>
    with HyperlanePalette {
  final _frame = HyperlaneFrame();

  @override
  void initState() {
    super.initState();
    final sample = SampleCatbotSignal(duration: const Duration(minutes: 3));
    for (var i = 0; i < 5; i++) {
      _frame.advance(sample, Duration(milliseconds: 90000 + 33 * i), .033);
    }
  }

  @override
  void dispose() {
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final ink = inkFor(look, widget.cover);
    final mirror = look == HyperlaneLook.mirrorPulse;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            HyperlaneBackdrop(
              look: look,
              cover: widget.cover,
              ink: ink,
              frame: _frame,
            ),
            Column(
              children: [
                const SizedBox(height: 17),
                Expanded(
                  child: HyperlaneArt(
                    look: look,
                    cover: widget.cover,
                    ink: ink,
                    frame: _frame,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                  child: ValueListenableBuilder(
                    valueListenable: widget.line,
                    builder: (_, i, _) => Text(
                      widget.lines[i],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: lyricsFontStyle(
                        context,
                        const TextStyle(
                          fontSize: 22,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!mirror)
                  CustomPaint(
                    size: const Size(298, 54),
                    painter: HyperlaneSpectrum(look, ink, _frame),
                  ),
                SizedBox(height: mirror ? 33 : 17),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
