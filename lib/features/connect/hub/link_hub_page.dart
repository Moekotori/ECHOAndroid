import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/remembered_scroll.dart';

import '../../../design/page_memory.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/colors.dart';
import '../../../design/frosted_header.dart';
import '../../../design/icon_button.dart';
import '../../../design/morph_tabs.dart';
import '../../../design/motion.dart';
import '../../../design/toast.dart';
import '../../broadcast/podcast_page.dart';
import '../../broadcast/radio_page.dart';
import '../../cloud/cloud_sources_pane.dart';
import '../remote_controller.dart';
import 'devices_pane.dart';
import 'hub_models.dart';
import 'hub_sheets.dart';
import 'link_directory.dart';
import 'link_hub_services.dart';
import 'podcast_pane.dart';
import 'radio_pane.dart';
import 'sources_pane.dart';
import '../../../l10n/localization.dart';
import '../../../design/page_surface.dart';

/// 「互联」标签页：设备（Echo Link、投放）、来源（服务器与网盘）、电台、播客。
///
/// 样例模式传入 [data]，来源、电台、播客使用样例分页；正式版不传 [data]，
/// 用 [cloud]、[broadcasts] 打开真实页面，缺少的能力不显示对应分页。
class LinkHubPage extends StatefulWidget {
  const LinkHubPage({
    super.key,
    required this.directory,
    required this.remote,
    this.data,
    this.services = const LinkHubServices(),
    this.broadcasts,
    this.initialTab = 0,
    this.rememberTab = true,
    this.cloud,
    this.navidrome,
  });
  final HubSnapshot? data;
  final LinkHubServices services;
  final BroadcastLibrary? broadcasts;

  /// 当前连接设备的会话：播放回显、遥控模式。
  final RemoteController remote;

  /// 由应用装配持有：离开互联页后仍保持发现与连接。
  final LinkDirectory directory;
  final int initialTab;
  final bool rememberTab;
  final CloudLibrary? cloud;
  final NavidromeLibrary? navidrome;

  @override
  State<LinkHubPage> createState() => _LinkHubPageState();
}

class _LinkHubPageState extends State<LinkHubPage> {
  static const _bar = 56.0;
  String? _selectedTab;
  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  late final _memory = PageMemory.maybeOf(context);
  final _frost = FrostController();
  final _radio = GlobalKey<RadioPageState>();
  final _podcasts = GlobalKey<PodcastPageState>();

  @override
  void initState() {
    super.initState();
    if (widget.rememberTab) _selectedTab = _memory?.read<String>('link/tab');
    _scroll.addListener(() => _frost.update(_scroll.offset));
  }

  @override
  void dispose() {
    _position.dispose();
    _frost.dispose();
    super.dispose();
  }

  void _select(String id) {
    setState(() => _selectedTab = id);
    _memory?.write('link/tab', id);
  }

  List<_HubTab> _tabs(BuildContext context) {
    final data = widget.data;
    final l10n = context.l10n;
    return [
      _HubTab(
        'devices',
        l10n.devices,
        () => DevicesPane(
          data: data,
          directory: widget.directory,
          remote: widget.remote,
          services: widget.services,
        ),
        onAdd: () => showAddLinkSheet(context, widget.directory),
      ),
      if (widget.cloud != null || data != null)
        _HubTab(
          'sources',
          l10n.sources,
          // 有网盘能力时（含样例网盘）只显示真实来源页，添加入口在页内。
          () => switch (widget.cloud) {
            final library? => CloudSourcesPane(
              library: library,
              navidrome: widget.navidrome,
            ),
            null => SourcesPane(data: data!),
          },
          onAdd: widget.cloud != null
              ? null
              : () => showEchoToast(context, l10n.chooseSourceType),
        ),
      // 电台和播客用真实页面（样例模式下接样例目录），没有这项能力时退回样例分页。
      if (widget.broadcasts case final library?)
        _HubTab(
          'radio',
          l10n.radio,
          () => RadioPage(
            key: _radio,
            library: library,
            memoryKey: 'link/radio-page',
          ),
          fill: true,
          onAdd: () => _radio.currentState?.add(),
        )
      else if (data != null)
        _HubTab(
          'radio',
          l10n.radio,
          () => RadioPane(data: data),
          onAdd: () => showEchoToast(context, l10n.addCustomRadioStream),
        ),
      if (widget.broadcasts case final library?)
        _HubTab(
          'podcasts',
          l10n.podcasts,
          () => PodcastPage(
            key: _podcasts,
            library: library,
            memoryKey: 'link/podcast-page',
          ),
          fill: true,
          onAdd: () => _podcasts.currentState?.add(),
        )
      else if (data != null)
        _HubTab(
          'podcasts',
          l10n.podcasts,
          () => PodcastPane(data: data),
          onAdd: () => showEchoToast(context, l10n.addPodcastSubscription),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final tabs = _tabs(context);
    final savedIndex = tabs.indexWhere((tab) => tab.id == _selectedTab);
    final index = savedIndex < 0
        ? widget.initialTab.clamp(0, tabs.length - 1)
        : savedIndex;
    final tab = tabs[index];
    _position.restore(context, 'link/${tab.id}');
    final c = EchoColors.of(context);
    final pane = KeyedSubtree(key: ValueKey(index), child: tab.build());
    final tablet = useTabletLandscape(context);
    return PageSurface(
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: FrostedHeaderDelegate(
              extent: pad.top + _bar,
              frost: _frost,
              child: Padding(
                padding: EdgeInsets.only(top: pad.top),
                child: SizedBox(
                  height: _bar,
                  child: Row(
                    children: [
                      // 平板横屏和首页、曲库一样，标签左对齐到内容边。
                      SizedBox(width: tablet ? 8 : 48),
                      Expanded(
                        child: Align(
                          alignment: tablet
                              ? Alignment.centerLeft
                              : Alignment.center,
                          child: tabs.length == 1
                              ? Text(
                                  tab.label,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: c.fg,
                                  ),
                                )
                              : MorphTabs(
                                  labels: [for (final t in tabs) t.label],
                                  index: index,
                                  onChanged: (i) {
                                    if (i != index) _select(tabs[i].id);
                                  },
                                ),
                        ),
                      ),
                      if (tab.onAdd case final onAdd?)
                        EchoIconButton(
                          icon: Icons.add_rounded,
                          label: context.l10n.add,
                          onTap: onAdd,
                        )
                      else
                        const SizedBox(width: 40),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (tab.fill)
            SliverFillRemaining(hasScrollBody: true, child: pane)
          else ...[
            SliverToBoxAdapter(
              child: AnimatedSwitcher(
                duration: Motion.of(context, const Duration(milliseconds: 320)),
                reverseDuration: Motion.of(context, Motion.fast),
                switchInCurve: Motion.emphasized,
                switchOutCurve: Motion.exit,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: anim.drive(
                      Tween(begin: const Offset(0, .012), end: Offset.zero),
                    ),
                    child: child,
                  ),
                ),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, ?current],
                ),
                child: pane,
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 16)),
          ],
        ],
      ),
    );
  }
}

/// 互联页的一个分页：标题、内容和标题栏右侧的添加操作。
class _HubTab {
  const _HubTab(
    this.id,
    this.label,
    this.build, {
    this.onAdd,
    this.fill = false,
  });
  final String id, label;
  final Widget Function() build;
  final VoidCallback? onAdd;

  /// 内容自带滚动（正式电台、播客页），占满标题栏下方。
  final bool fill;
}
