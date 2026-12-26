import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import 'headphone_browser.dart';
import 'headphone_rows.dart';

/// 按首字母分组后的品牌表：一行字母标题跟着该字母的品牌。
/// 行高固定，字母索引据此直接算出每个字母的位置。
final class BrandIndex {
  factory BrandIndex(List<HeadphoneBrand> brands) {
    final items = <({String? letter, HeadphoneBrand? brand})>[];
    final offsets = <String, double>{};
    var offset = 0.0;
    String? last;
    for (final b in brands) {
      final letter = brandLetter(b.name);
      if (letter != last) {
        offsets[letter] = offset;
        items.add((letter: letter, brand: null));
        offset += letterRowExtent;
        last = letter;
      }
      items.add((letter: null, brand: b));
      offset += brandRowExtent;
    }
    return BrandIndex._(items, offsets);
  }

  BrandIndex._(this.items, this.offsets);

  final List<({String? letter, HeadphoneBrand? brand})> items;

  /// 各字母标题在品牌表内的纵向位置。
  final Map<String, double> offsets;

  List<String> get letters => offsets.keys.toList();

  double extentOf(int i) =>
      items[i].letter != null ? letterRowExtent : brandRowExtent;
}

/// 品牌表的字母标题行。
class LetterRow extends StatelessWidget {
  const LetterRow(this.letter, {super.key});
  final String letter;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      height: letterRowExtent,
      alignment: AlignmentDirectional.bottomStart,
      padding: const EdgeInsetsDirectional.fromSTEB(24, 0, 24, 6),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: c.fg3,
        ),
      ),
    );
  }
}

/// 右侧字母索引：按住上下滑动，滑到哪个字母就跳到哪组品牌，
/// 左边冒出一个大字气泡，每换一个字母轻震一下。
class AlphaScrubber extends StatefulWidget {
  const AlphaScrubber({
    super.key,
    required this.letters,
    required this.onLetter,
    required this.haptics,
    required this.label,
  });

  final List<String> letters;
  final ValueChanged<String> onLetter;
  final bool haptics;
  final String label;

  @override
  State<AlphaScrubber> createState() => _AlphaScrubberState();
}

class _AlphaScrubberState extends State<AlphaScrubber> {
  int? _index;

  /// 气泡淡出时仍显示最后一个字母。
  int _last = 0;
  double _row = 16;
  static const _pad = 6.0;

  void _at(Offset local) {
    final n = widget.letters.length;
    if (n == 0) return;
    final i = ((local.dy - _pad) / _row).floor().clamp(0, n - 1);
    if (i == _index) return;
    if (widget.haptics) EchoHaptics.selectionClick(context);
    setState(() => _index = _last = i);
    widget.onLetter(widget.letters[i]);
  }

  void _end([_]) => setState(() => _index = null);

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final active = _index != null;
    return LayoutBuilder(
      builder: (context, box) {
        final n = widget.letters.length;
        _row = n == 0 ? 16 : ((box.maxHeight - _pad * 2) / n).clamp(10.0, 17.0);
        return Semantics(
          label: widget.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _at(d.localPosition),
            onTapUp: _end,
            onVerticalDragStart: (d) => _at(d.localPosition),
            onVerticalDragUpdate: (d) => _at(d.localPosition),
            onVerticalDragEnd: _end,
            onVerticalDragCancel: _end,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: Motion.of(context, Motion.fast),
                  width: 26,
                  padding: const EdgeInsets.symmetric(vertical: _pad),
                  decoration: BoxDecoration(
                    color: active ? c.surface : c.surface.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, l) in widget.letters.indexed)
                        SizedBox(
                          height: _row,
                          child: Center(
                            child: Text(
                              l,
                              style: TextStyle(
                                fontSize: _row < 14 ? 9.5 : 10.5,
                                fontWeight: FontWeight.w600,
                                color: i == _index ? c.fg : c.fg3,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Positioned(
                  right: 36,
                  top: _pad + _last * _row + _row / 2 - 27,
                  child: IgnorePointer(
                    child: AnimatedScale(
                      scale: active ? 1 : .5,
                      duration: Motion.of(context, Motion.medium),
                      curve: Motion.springOf(context),
                      alignment: Alignment.centerRight,
                      child: AnimatedOpacity(
                        opacity: active ? 1 : 0,
                        duration: Motion.of(context, Motion.fast),
                        child: Container(
                          width: 54,
                          height: 54,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.fg,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(27),
                              bottomLeft: Radius.circular(27),
                              topRight: Radius.circular(27),
                              bottomRight: Radius.circular(8),
                            ),
                          ),
                          child: Text(
                            n == 0 ? '' : widget.letters[_last.clamp(0, n - 1)],
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: c.bg,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
