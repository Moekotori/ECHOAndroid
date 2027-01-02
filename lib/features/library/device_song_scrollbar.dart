import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/rendering.dart' show RenderSliver, RenderSliverGrid;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import 'track_tile.dart';

/// 拖动时只预览目标序号，松手才移动列表，避免为路过的曲目读取封面和元数据。
class DeviceSongScrollbar extends StatefulWidget {
  const DeviceSongScrollbar({
    super.key,
    required this.scroll,
    required this.list,
    required this.count,
    required this.topInset,
    this.label,
    this.itemExtent = TrackTile.extent,
    this.leading = 0,
  });

  final ScrollController scroll;
  final GlobalKey list;
  final int count;
  final double topInset;
  final double itemExtent;
  final String? label;
  final int leading;

  @override
  State<DeviceSongScrollbar> createState() => _DeviceSongScrollbarState();
}

class _DeviceSongScrollbarState extends State<DeviceSongScrollbar> {
  static const _height = 48.0;
  double? _drag;
  double _grab = 0;

  double get _fraction {
    final controller = widget.scroll;
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      return 0;
    }
    final max = controller.position.maxScrollExtent;
    return max > 0 ? (controller.offset / max).clamp(0.0, 1.0) : 0;
  }

  int _index(double fraction) => ((widget.count - 1) * fraction).round();

  String _label(double fraction) =>
      '${_index(fraction.clamp(0.0, 1.0)) + 1} / ${widget.count}';

  void _jump(double fraction) {
    final sliver = widget.list.currentContext?.findRenderObject();
    if (sliver is! RenderSliver ||
        !sliver.attached ||
        !widget.scroll.hasClients) {
      return;
    }
    final max = widget.scroll.position.maxScrollExtent;
    final index = _index(fraction) + widget.leading;
    final offset = sliver is RenderSliverGrid
        ? sliver.gridDelegate
              .getLayout(sliver.constraints)
              .getGeometryForChildIndex(index)
              .scrollOffset
        : index * widget.itemExtent;
    final target =
        sliver.constraints.precedingScrollExtent + offset - widget.topInset;
    widget.scroll.jumpTo(
      fraction <= 0
          ? 0
          : fraction >= 1
          ? max
          : target.clamp(0.0, max),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    return SizedBox(
      width: 24,
      child: LayoutBuilder(
        builder: (context, box) {
          final travel = box.maxHeight - _height;
          if (travel < _height) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: widget.scroll,
            builder: (context, _) {
              final fraction = _drag ?? _fraction;
              final active = _drag != null;
              final value = _label(fraction);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  if (active)
                    Positioned(
                      right: 28,
                      top: fraction * travel,
                      height: _height,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.fg,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            child: Text(
                              value,
                              style: TextStyle(
                                color: colors.bg,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    key: const ValueKey('song-thumb'),
                    top: fraction * travel,
                    height: _height,
                    left: 0,
                    right: 0,
                    child: Semantics(
                      slider: true,
                      label: widget.label ?? context.l10n.localTracksHeader,
                      value: value,
                      increasedValue: fraction < 1
                          ? _label(fraction + .05)
                          : null,
                      decreasedValue: fraction > 0
                          ? _label(fraction - .05)
                          : null,
                      onIncrease: fraction < 1
                          ? () => _jump(fraction + .05)
                          : null,
                      onDecrease: fraction > 0
                          ? () => _jump(fraction - .05)
                          : null,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        onVerticalDragStart: (details) {
                          _grab = details.globalPosition.dy - fraction * travel;
                          setState(() => _drag = fraction);
                        },
                        onVerticalDragUpdate: (details) => setState(() {
                          _drag = ((details.globalPosition.dy - _grab) / travel)
                              .clamp(0.0, 1.0);
                        }),
                        onVerticalDragEnd: (_) {
                          if (_drag case final target?) _jump(target);
                          setState(() => _drag = null);
                        },
                        onVerticalDragCancel: () =>
                            setState(() => _drag = null),
                        child: Align(
                          alignment: const Alignment(.65, 0),
                          child: Container(
                            width: active ? 9 : 5,
                            height: 40,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              color: active
                                  ? colors.fg
                                  : colors.fg3.withValues(alpha: .72),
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
        },
      ),
    );
  }
}
