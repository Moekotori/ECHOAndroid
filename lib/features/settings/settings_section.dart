import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import 'link_tiles.dart';
import 'settings_catalog.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';
import '../../design/glass.dart';

/// 一组设置：可选的组标题、卡片、可选的卡片下方注释。
class SettingSectionView extends StatelessWidget {
  const SettingSectionView({
    super.key,
    required this.page,
    required this.index,
    this.highlight,
  });

  final SettingPage page;
  final int index;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final section = page.sections[index];
    final rows = section.rows;
    if (section.tiles) {
      return LinkTiles(links: rows.whereType<WebLinkSetting>().toList());
    }
    if (section.plain) {
      final Widget plain = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (section.title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 28, 32, 10),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  height: 18 / 13,
                  fontWeight: FontWeight.w500,
                  color: c.fg2,
                ),
              ),
            ),
          for (final row in rows) SettingRowView(row: row),
        ],
      );
      return switch (section.visible) {
        final visible? => Reveal(visible: visible(s), child: plain),
        null => plain,
      };
    }
    if (section.visible case final visible?) {
      return Reveal(
        visible: visible(s),
        child: _card(context, c, s, section, rows),
      );
    }
    return _card(context, c, s, section, rows);
  }

  Widget _card(
    BuildContext context,
    EchoColors c,
    SettingsController s,
    SettingSection section,
    List<SettingRow> rows,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, section.title == null ? 20 : 28, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (section.title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  height: 18 / 13,
                  fontWeight: FontWeight.w500,
                  color: c.fg2,
                ),
              ),
            ),
          SettingsCard(
            children: [
              if (section.notice case final notice?)
                Reveal(
                  visible: notice.when(s),
                  child: SettingNoticeStrip(notice: notice),
                ),
              for (var i = 0; i < rows.length; i++)
                Reveal(
                  visible: rowVisible(context, rows[i]),
                  child: SettingRowFrame(
                    first: i == 0,
                    inset: rowInset(rows[i]),
                    highlight: page.rowId(index, i) == highlight,
                    child: SettingRowView(row: rows[i]),
                  ),
                ),
            ],
          ),
          if (section.footer case final footer?)
            section.centerFooter
                ? Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
                    child: Text(
                      footer,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 18 / 12,
                        letterSpacing: .2,
                        color: c.fg3,
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      footer,
                      style: TextStyle(
                        fontSize: 12,
                        height: 18 / 12,
                        color: c.fg3,
                      ),
                    ),
                  ),
        ],
      ),
    );
  }
}

class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GlassCard(
    radius: 20,
    clip: true,
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );
}

/// 显示或收起一段内容：高度和不透明度一起过渡，收起后不再占位。
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.visible, required this.child});
  final bool visible;
  final Widget child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 280),
    value: widget.visible ? 1 : 0,
  );
  late final _v = CurvedAnimation(
    parent: _c,
    curve: Motion.emphasized,
    reverseCurve: Curves.easeInOutCubic,
  );

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (old.visible == widget.visible) return;
    if (Motion.reduced(context)) {
      _c.value = widget.visible ? 1 : 0;
      return;
    }
    _c.duration = Motion.of(context, const Duration(milliseconds: 380));
    _c.reverseDuration = Motion.of(context, const Duration(milliseconds: 280));
    widget.visible ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _v.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) {
      if (_c.isDismissed) return const SizedBox.shrink();
      return ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: _v.value,
          child: Opacity(opacity: _v.value.clamp(0.0, 1.0), child: child),
        ),
      );
    },
    child: widget.child,
  );
}

/// 行外框：顶部分隔线（从文字起点画起），以及从搜索跳过来时的定位和闪烁。
class SettingRowFrame extends StatefulWidget {
  const SettingRowFrame({
    super.key,
    required this.first,
    required this.inset,
    required this.child,
    this.highlight = false,
  });

  final bool first, highlight;
  final double inset;
  final Widget child;

  @override
  State<SettingRowFrame> createState() => _SettingRowFrameState();
}

class _SettingRowFrameState extends State<SettingRowFrame>
    with SingleTickerProviderStateMixin {
  late final _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: 1,
  );
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    if (!widget.highlight) return;
    // 等页面推入动画结束再滚动和闪烁，避免和转场抢视线。
    _delay = Timer(const Duration(milliseconds: 460), () {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: .4,
        duration: Motion.of(context, const Duration(milliseconds: 460)),
        curve: Motion.emphasized,
      );
      _flash.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Stack(
      children: [
        AnimatedBuilder(
          animation: _flash,
          builder: (context, child) {
            final t = _flash.value;
            final a = t < .3
                ? 1.0
                : 1 - Curves.easeOut.transform((t - .3) / .7);
            return DecoratedBox(
              decoration: BoxDecoration(color: c.fg.withValues(alpha: .1 * a)),
              child: child,
            );
          },
          child: widget.child,
        ),
        if (!widget.first)
          Positioned(
            top: 0,
            left: widget.inset,
            right: 0,
            child: Container(
              height: .5,
              color: c.isDark
                  ? const Color(0x1FFFFFFF)
                  : const Color(0x1A111118),
            ),
          ),
      ],
    );
  }
}
