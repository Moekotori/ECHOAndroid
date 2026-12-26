import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';

const indexLetters = [
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', '#', //
];

/// 右侧首字母索引。点按或上下拖动跳转；拖动时左侧浮出大字母气泡，每换一个字母轻震一次。
class AlphaIndex extends StatefulWidget {
  const AlphaIndex({
    super.key,
    required this.available,
    this.descending = false,
    required this.current,
    required this.onSelect,
  });

  final Set<String> available;
  final bool descending;
  final ValueListenable<String?> current;

  /// [animate] 为 false 表示拖动中，应立即跳转。
  final void Function(String letter, {required bool animate}) onSelect;

  @override
  State<AlphaIndex> createState() => _AlphaIndexState();
}

class _AlphaIndexState extends State<AlphaIndex> {
  static const _row = 13.0;
  String? _active;
  bool _dragging = false;

  static final _reverseLetters = indexLetters.reversed.toList(growable: false);
  List<String> get _letters =>
      widget.descending ? _reverseLetters : indexLetters;

  String? _letterAt(double dy) {
    final i = (dy / _row).floor().clamp(0, _letters.length - 1);
    for (var d = 0; d < _letters.length; d++) {
      for (final j in [i + d, i - d]) {
        if (j >= 0 &&
            j < _letters.length &&
            widget.available.contains(_letters[j])) {
          return _letters[j];
        }
      }
    }
    return null;
  }

  void _hit(double dy, {required bool animate}) {
    final l = _letterAt(dy);
    if (l == null || l == _active) return;
    EchoHaptics.selectionClick(context);
    setState(() => _active = l);
    widget.onSelect(l, animate: animate);
  }

  void _end() => setState(() => _dragging = false);

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.tintInk(CoverTint.of(context));
    final bubbleIndex = _letters.indexOf(_active ?? 'A');

    return SizedBox(
      width: 22,
      height: _row * _letters.length,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 90),
            right: 34,
            top: bubbleIndex * _row + _row / 2 - 26,
            child: IgnorePointer(
              child: AnimatedScale(
                scale: _dragging ? 1 : .3,
                duration: Motion.of(context, Motion.medium),
                curve: _dragging ? Motion.spring : Motion.exit,
                alignment: Alignment.centerRight,
                child: AnimatedOpacity(
                  opacity: _dragging ? 1 : 0,
                  duration: Motion.of(context, Motion.fast),
                  child: Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.fg,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x40000000),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Text(
                      _active ?? '',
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
          Semantics(
            label: context.l10n.jumpByLetter,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _hit(d.localPosition.dy, animate: true),
              onVerticalDragStart: (d) {
                setState(() => _dragging = true);
                _hit(d.localPosition.dy, animate: false);
              },
              onVerticalDragUpdate: (d) =>
                  _hit(d.localPosition.dy, animate: false),
              onVerticalDragEnd: (_) => _end(),
              onVerticalDragCancel: _end,
              child: ValueListenableBuilder<String?>(
                valueListenable: widget.current,
                builder: (context, current, _) => Column(
                  children: [
                    for (final l in _letters)
                      SizedBox(
                        height: _row,
                        width: 22,
                        // 触摸区宽 22，字母只占靠右的 14，给左边的行内按钮让位。
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: 1,
                          child: SizedBox(
                            width: 14,
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: Motion.of(context, Motion.fast),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  height: 1,
                                  fontWeight: FontWeight.w600,
                                  color: l == current
                                      ? ink
                                      : widget.available.contains(l)
                                      ? c.fg2
                                      : c.fg3.withValues(alpha: .45),
                                ),
                                child: Text(l),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
