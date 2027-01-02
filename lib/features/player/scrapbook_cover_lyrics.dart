import 'package:material_ui/material_ui.dart';

import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/styles/scrapbook_ink.dart';
import 'cover_lyric_caption.dart';

/// 「手帐拼贴」封面页的歌词条：从横线本撕下的一条，写着上一句、当前句和下一句。
class ScrapbookCoverLyrics extends StatelessWidget {
  const ScrapbookCoverLyrics({
    super.key,
    required this.lines,
    required this.clock,
    required this.onTap,
  });

  static const _row = 28.0;
  static const height = _row * 3 + 8;

  final List<LyricLine> lines;
  final LyricsClock clock;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    semanticLabel: context.l10n.lyrics,
    onTap: onTap,
    child: CustomPaint(
      painter: const _RuledStrip(row: _row),
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(30, 4, 6, 4),
          child: ValueListenableBuilder<int>(
            valueListenable: clock,
            builder: (context, current, _) {
              final preview = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = current - 1; i <= current + 1; i++)
                    SizedBox(
                      height: _row,
                      child: i < 0 || i >= lines.length
                          ? null
                          : Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: i == current
                                  ? ScrapbookMarker(
                                      key: ValueKey(i),
                                      on: true,
                                      bottom: 5,
                                      child: _text(
                                        lines[i].text,
                                        current: true,
                                      ),
                                    )
                                  : _text(lines[i].text, current: false),
                            ),
                    ),
                ],
              );
              final line = current < 0 ? null : lines.elementAtOrNull(current);
              return line == null
                  ? preview
                  : CoverLyricCaption(
                      line: line,
                      clock: clock,
                      compact: preview,
                      style: const TextStyle(
                        fontSize: 19,
                        height: 1.2,
                        color: ScrapbookInk.ink,
                      ),
                    );
            },
          ),
        ),
      ),
    ),
  );

  Widget _text(String text, {required bool current}) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: current ? 19 : 15,
      height: 1.2,
      color: current ? ScrapbookInk.ink : ScrapbookInk.soft(.38),
    ),
  );
}

/// 每行底下一条淡蓝格线，左边一条红色页边线。
class _RuledStrip extends CustomPainter {
  const _RuledStrip({required this.row});

  final double row;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ScrapbookInk.rule
      ..strokeWidth = 1;
    for (var y = 4 + row; y <= size.height; y += row) {
      canvas.drawLine(Offset(0, y - .5), Offset(size.width, y - .5), paint);
    }
    canvas.drawLine(
      const Offset(18, 0),
      Offset(18, size.height),
      paint..color = ScrapbookInk.margin,
    );
  }

  @override
  bool shouldRepaint(_RuledStrip old) => old.row != row;
}
