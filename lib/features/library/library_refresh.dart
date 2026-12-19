import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';

/// 扫描任务由原生层管理。下拉指示器在请求受理后交给吸顶页头显示进度。
class LibraryRefresh extends StatefulWidget {
  const LibraryRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
    required this.headerHeight,
    required this.onSearch,
    required this.searchOpen,
  });
  final Widget child;
  final Future<void> Function()? onRefresh;
  final double headerHeight;
  final VoidCallback? onSearch;
  final ValueNotifier<bool> searchOpen;

  @override
  State<LibraryRefresh> createState() => _LibraryRefreshState();
}

class _LibraryRefreshState extends State<LibraryRefresh> {
  final _scrolling = ValueNotifier(false);

  bool _onScroll(ScrollNotification n) {
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
      if (n is ScrollStartNotification) _scrolling.value = true;
      if (n is ScrollEndNotification) _scrolling.value = false;
    }
    return false;
  }

  @override
  void dispose() {
    _scrolling.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final padding = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: RefreshIndicator(
              color: c.fg,
              backgroundColor: c.bg,
              edgeOffset: padding.top + widget.headerHeight,
              notificationPredicate: (n) =>
                  n.depth == 0 &&
                  n.metrics.axis == Axis.vertical &&
                  widget.onRefresh != null &&
                  !widget.searchOpen.value,
              onRefresh: () async {
                await widget.onRefresh?.call();
              },
              child: widget.child,
            ),
          ),
        ),
        if (widget.onSearch != null)
          Positioned(
            left: padding.left + 16,
            bottom:
                padding.bottom + MediaQuery.viewInsetsOf(context).bottom + 12,
            child: ListenableBuilder(
              listenable: Listenable.merge([_scrolling, widget.searchOpen]),
              builder: (context, _) {
                final open = widget.searchOpen.value;
                final hidden = !open && _scrolling.value;
                return IgnorePointer(
                  ignoring: hidden,
                  child: AnimatedOpacity(
                    opacity: hidden ? 0 : 1,
                    duration: Motion.of(context, Motion.fast),
                    child: Material(
                      color: c.bg,
                      elevation: 3,
                      shape: const CircleBorder(),
                      child: EchoIconButton(
                        icon: open ? Icons.close_rounded : Icons.search_rounded,
                        label: open
                            ? context.l10n.cancel
                            : context.l10n.searchLibrary,
                        onTap: widget.onSearch,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
