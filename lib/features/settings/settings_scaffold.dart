import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/remembered_scroll.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/frosted_header.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../../design/page_surface.dart';

const _bar = 48.0;

/// 大标题页：大标题随内容滚走，顶栏同时淡入一个居中的小标题并变成毛玻璃。
class LargeTitleScaffold extends StatefulWidget {
  const LargeTitleScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.onBack,
    this.trailing,
    this.largeTitle = true,
    this.scrollMemoryKey,
    this.settingsSection,
    this.readableWidth = true,
  });

  final String title;
  final List<Widget> slivers;
  final VoidCallback? onBack;
  final Widget? trailing;
  final String? scrollMemoryKey;
  final String? settingsSection;

  /// 页面自带头图时不画大标题，小标题等头图滚出顶栏后再淡入。
  final bool largeTitle;

  /// 平板上把内容收在居中的可读宽度内；自带多栏或画廊的页面关掉。
  final bool readableWidth;

  /// 平板上内容区的最大宽度。
  static const readableMaxWidth = 760.0;

  @override
  State<LargeTitleScaffold> createState() => _LargeTitleScaffoldState();
}

class _LargeTitleScaffoldState extends State<LargeTitleScaffold> {
  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  final _frost = FrostController();
  final _mini = ValueNotifier<double>(0);
  final _titleKey = GlobalKey();
  double _titleHeight = 38;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset;
      _frost.update(y - 8);
      // The large title may wrap with larger system fonts. Crossfade only as
      // its last line scrolls behind the header.
      if (widget.largeTitle && y <= _titleHeight) {
        final title = _titleKey.currentContext?.findRenderObject();
        if (title is RenderBox && title.hasSize) {
          _titleHeight = title.size.height;
        }
      }
      final end = widget.largeTitle ? _titleHeight : 88.0;
      _mini.value = ((y - end + 16) / 16).clamp(0.0, 1.0);
    });
  }

  @override
  void dispose() {
    _position.dispose();
    _frost.dispose();
    _mini.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final settings = ModalRoute.of(context)?.settings;
    final key =
        widget.scrollMemoryKey ??
        (settings?.name == 'memory/settings'
            ? 'settings/${settings!.arguments}'
            : null);
    if (key != null) _position.restore(context, key);
    final compact =
        useLandscapeLayout(context) && MediaQuery.sizeOf(context).height < 550;
    return PageSurface(
      child: LayoutBuilder(
        builder: (context, box) => _page(context, box, pad, compact),
      ),
    );
  }

  Widget _page(
    BuildContext context,
    BoxConstraints box,
    EdgeInsets pad,
    bool compact,
  ) {
    // 结构固定为一个 SliverPadding，旋转时子页面状态不丢。
    final inset = widget.readableWidth && isTabletLayout(context)
        ? ((box.maxWidth - LargeTitleScaffold.readableMaxWidth) / 2).clamp(
            0.0,
            double.infinity,
          )
        : 0.0;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: FrostedHeaderDelegate(
            extent: pad.top + _bar,
            frost: _frost,
            child: Padding(
              padding: EdgeInsets.only(top: pad.top),
              child: Container(
                height: _bar,
                // 平板上返回键随内容收进居中的阅读宽度，和大标题左缘对齐。
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: widget.onBack == null
                          ? null
                          : _BackButton(onTap: widget.onBack!),
                    ),
                    Expanded(
                      child: _MiniTitle(
                        text: widget.title,
                        progress: compact
                            ? const AlwaysStoppedAnimation(1.0)
                            : _mini,
                      ),
                    ),
                    SizedBox(width: 64, child: Center(child: widget.trailing)),
                  ],
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (!compact && widget.largeTitle)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: LayoutBuilder(
                      builder: (context, box) => Row(
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: box.maxWidth),
                            child: LargeTitle(
                              key: _titleKey,
                              text: widget.title,
                            ),
                          ),
                          if (EchoColors.of(context).springChime)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 12,
                                ),
                                child: _SpringHeading(widget.settingsSection),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ...widget.slivers,
            ],
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 16)),
      ],
    );
  }
}

/// PC 设置页的六行插画。优先给标题分配空间，只裁掉左侧空白。
class _SpringHeading extends StatelessWidget {
  const _SpringHeading(this.section);
  final String? section;

  @override
  Widget build(BuildContext context) {
    final row = switch (section) {
      null => null,
      'sound' || 'effects' || 'playback' => 1,
      'lyrics' || 'appearance' => 2,
      'library' => 3,
      'link' || 'scrobble' || 'echoPro' => 4,
      'backup' || 'plugins' || 'shortcuts' => 5,
      _ => 0,
    };
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 108) return const SizedBox.shrink();
        const height = 41.0;
        return SizedBox(
          height: height,
          child: Stack(
            children: [
              Positioned(
                right: 0,
                top: -height * (row ?? 0),
                width: height * 6,
                height: row == null ? height : height * 6,
                child: SpringArt(
                  row == null ? 'festoon' : 'panels',
                  decodeWidth: 768,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

const largeTitleStyle = TextStyle(
  fontSize: 30,
  height: 38 / 30,
  fontWeight: FontWeight.w700,
);
const rowTitleStyle = TextStyle(
  fontSize: 16,
  height: 22 / 16,
  fontWeight: FontWeight.w400,
);

class LargeTitle extends StatelessWidget {
  const LargeTitle({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: largeTitleStyle.copyWith(color: EchoColors.of(context).fg),
  );
}

class _MiniTitle extends StatelessWidget {
  const _MiniTitle({required this.text, required this.progress});
  final String text;
  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: progress,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child),
    ),
    child: Text(
      text,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: EchoColors.of(context).fg,
      ),
    ),
  );
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    onTap: onTap,
    semanticLabel: context.l10n.back,
    child: SizedBox(
      height: _bar,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          // 箭头笔画左缘和下面大标题的左缘（20）对齐。
          padding: const EdgeInsets.only(left: 10),
          child: Icon(
            Icons.chevron_left_rounded,
            size: 28,
            color: EchoColors.of(context).fg,
          ),
        ),
      ),
    ),
  );
}
