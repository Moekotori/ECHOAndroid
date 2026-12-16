import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/design/icon_button.dart';
import 'package:echo_mobile/design/morph_tabs.dart';
import 'package:echo_mobile/design/motion.dart';
import 'package:echo_mobile/design/press_highlight.dart';
import 'package:echo_mobile/design/stagger.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:material_ui/material_ui.dart';

/// 首页侧边菜单的设计样例（未接入正式首页）：打开即是菜单展开的状态。
/// 点左上角菜单键或从左缘右滑打开，点遮罩或左滑收起。`?theme=dark` 切深色，
/// `?closed=1` 从收起状态开始。
void main() => runApp(const _Preview());

class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final dark = Uri.base.queryParameters['theme'] == 'dark';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      theme: echoTheme(Brightness.light),
      darkTheme: echoTheme(Brightness.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: _Shell(open: Uri.base.queryParameters['closed'] != '1'),
    );
  }
}

/// 首页外壳 + 菜单层。菜单盖住整屏（含迷你播放条和底栏），首页随之轻微右移。
class _Shell extends StatefulWidget {
  const _Shell({required this.open});
  final bool open;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: Motion.slow,
    reverseDuration: Motion.medium,
  );
  late final _v = CurvedAnimation(
    parent: _c,
    curve: Motion.emphasized,
    reverseCurve: Motion.exit,
  );

  @override
  void initState() {
    super.initState();
    if (widget.open) {
      Future.delayed(const Duration(milliseconds: 400), _open);
    }
  }

  @override
  void dispose() {
    _v.dispose();
    _c.dispose();
    super.dispose();
  }

  void _open() => _c.forward();
  void _close() => _c.reverse();

  double _panelWidth(double w) => (w * .82).clamp(0, 320).toDouble();

  void _drag(DragUpdateDetails d, double width) =>
      _c.value += d.primaryDelta! / _panelWidth(width);

  void _settle(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() > 400) {
      v > 0 ? _open() : _close();
    } else {
      _c.value > .5 ? _open() : _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final panel = _panelWidth(width);
    return Material(
      color: c.bg,
      child: GestureDetector(
        onHorizontalDragUpdate: (d) => _drag(d, width),
        onHorizontalDragEnd: _settle,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _v.value;
            return Stack(
              children: [
                Transform.translate(
                  offset: Offset(28 * t, 0),
                  child: _HomeMock(onMenu: _open),
                ),
                if (t > 0)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _close,
                      child: ColoredBox(
                        color: Colors.black.withValues(
                          alpha: (c.isDark ? .5 : .22) * t,
                        ),
                      ),
                    ),
                  ),
                if (t > 0)
                  Positioned(
                    left: -panel * (1 - t),
                    top: 0,
                    bottom: 0,
                    width: panel,
                    child: _SideMenu(entrance: _c, onClose: _close),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ───────────────────────── 菜单 ─────────────────────────

class _Item {
  const _Item(this.icon, this.label, [this.value]);
  final IconData icon;
  final String label;

  /// 当前状态的一句话，没有就不显示。
  final String? value;
}

const _listen = [
  _Item(Icons.sensors_rounded, '电台'),
  _Item(Icons.podcasts_rounded, '播客'),
  _Item(Icons.headphones_rounded, '一起听歌'),
];

/// 「播放」组：USB 独占（开关行）之后的两项。
const _playback = [
  _Item(Icons.equalizer_rounded, '均衡器', '温暖人声'),
  _Item(Icons.bedtime_outlined, '睡眠定时', '23:40 停止'),
];

const _more = [
  _Item(Icons.extension_outlined, '插件', '3'),
  _Item(Icons.translate_rounded, '语言', '简体中文'),
];

class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.entrance, required this.onClose});
  final Animation<double> entrance;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    var order = 0;
    Widget enter(Widget child) =>
        ListEntrance(controller: entrance, index: order++, child: child);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: c.dockShadow,
            blurRadius: 48,
            offset: const Offset(8, 0),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.only(top: pad.top + 28),
              sliver: SliverList.list(children: _items(enter, c)),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(0, 36, 0, pad.bottom + 24),
                  child: enter(const _Foot()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _items(Widget Function(Widget) enter, EchoColors c) => [
    enter(const _Head()),
    const SizedBox(height: 18),
    enter(_Label('收听')),
    for (final item in _listen) enter(_Row(item: item, onTap: onClose)),
    enter(_Label('播放')),
    enter(const _UsbRow()),
    for (final item in _playback) enter(_Row(item: item, onTap: onClose)),
    enter(
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 14, 28, 10),
        child: Container(height: 1, color: c.line),
      ),
    ),
    for (final item in _more) enter(_Row(item: item, onTap: onClose)),
  ];
}

/// 顶部：字标 + 本机与已连接设备的一行概况。
class _Head extends StatelessWidget {
  const _Head();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'ECHO',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3,
                  color: c.fg,
                ),
              ),
              const Spacer(),
              EchoIconButton(
                icon: c.isDark
                    ? Icons.dark_mode_outlined
                    : Icons.light_mode_outlined,
                iconSize: 21,
                color: c.fg2,
                label: '外观',
                onTap: () {},
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('本机 2,318 首', style: TextStyle(fontSize: 13.5, color: c.fg2)),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: c.fg, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text('Moe 的台式机', style: TextStyle(fontSize: 13.5, color: c.fg2)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 18, 28, 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.2,
        color: EchoColors.of(context).fg3,
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.item,
    required this.onTap,
    this.sub,
    this.trailing,
  });
  final _Item item;
  final VoidCallback onTap;

  /// 标签下的一行小字，例如独占中的解码器名称。
  final String? sub;

  /// 代替 [_Item.value] 的右侧控件，例如开关。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: PressHighlight(
          onTap: onTap,
          semanticLabel: item.label,
          child: SizedBox(
            height: sub == null ? 50 : 58,
            child: Row(
              children: [
                const SizedBox(width: 16),
                Icon(item.icon, size: 22, color: c.fg2),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: c.fg,
                        ),
                      ),
                      if (sub case final sub?)
                        Text(sub, style: TextStyle(fontSize: 12, color: c.fg3)),
                    ],
                  ),
                ),
                if (trailing case final trailing?)
                  trailing
                else if (item.value case final value?)
                  Text(value, style: TextStyle(fontSize: 13.5, color: c.fg3)),
                const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// USB 独占：常用开关直接放在菜单里，点整行即切换；打开后在标签下显示解码器。
class _UsbRow extends StatefulWidget {
  const _UsbRow();

  @override
  State<_UsbRow> createState() => _UsbRowState();
}

class _UsbRowState extends State<_UsbRow> {
  var _on = true;

  void _toggle() => setState(() => _on = !_on);

  @override
  Widget build(BuildContext context) => _Row(
    item: const _Item(Icons.usb_rounded, 'USB 独占'),
    sub: _on ? 'FiiO K7 · 24bit / 192kHz' : null,
    onTap: _toggle,
    trailing: EchoSwitch(
      value: _on,
      compact: true,
      activeColor: EchoColors.of(context).fg,
      onChanged: (v) => setState(() => _on = v),
    ),
  );
}

class _Foot extends StatelessWidget {
  const _Foot();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(fontSize: 12.5, color: c.fg3);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Row(
        children: [
          Text('ECHO 0.9.0', style: style),
          const Spacer(),
          Text('关于', style: style),
        ],
      ),
    );
  }
}

// ───────────────────────── 背后的首页（静态示意） ─────────────────────────

class _HomeMock extends StatelessWidget {
  const _HomeMock({required this.onMenu});
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: pad.top),
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  EchoIconButton(
                    icon: Icons.menu_rounded,
                    label: '菜单',
                    onTap: onMenu,
                  ),
                  Expanded(
                    child: Center(
                      child: MorphTabs(
                        labels: const ['本机', 'Moe 的台式机'],
                        index: 0,
                        onChanged: (_) {},
                      ),
                    ),
                  ),
                  EchoIconButton(
                    icon: Icons.history_rounded,
                    label: '听歌记录',
                    onTap: () {},
                  ),
                  EchoIconButton(
                    icon: Icons.search_rounded,
                    label: '搜索',
                    onTap: () {},
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: Text(
                '晚上好',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: c.fg,
                ),
              ),
            ),
          ],
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: pad.bottom + 16,
          child: Column(
            children: [
              _Pill(
                height: 64,
                child: Row(
                  children: [
                    const SizedBox(width: 10),
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: c.surfaceHigh,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '夜航星',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: c.fg,
                            ),
                          ),
                          Text(
                            '不才',
                            style: TextStyle(fontSize: 12.5, color: c.fg2),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.play_arrow_rounded, color: c.fg),
                    const SizedBox(width: 20),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _Pill(
                height: 62,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final icon in [
                      Icons.sensors_rounded,
                      Icons.library_music_outlined,
                      Icons.devices_rounded,
                      Icons.settings_outlined,
                    ])
                      Icon(icon, color: c.fg3, size: 23),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: c.isDark ? c.surface : Colors.white,
        borderRadius: BorderRadius.circular(height / 2),
        boxShadow: [BoxShadow(color: c.dockShadow, blurRadius: 24)],
      ),
      child: child,
    );
  }
}
