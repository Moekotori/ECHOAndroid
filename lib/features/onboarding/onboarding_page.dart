import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_reveal.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/sheet_button.dart';
import '../../l10n/localization.dart';
import '../library/library_overview_source.dart';
import '../library/ios_library_model.dart';
import '../library/ios_import_actions.dart';
import '../settings/library_folder_list.dart';
import '../settings/link_tiles.dart';
import '../settings/settings_catalog.dart' show echoSteamUrl;
import '../settings/settings_rows.dart';
import '../settings/settings_section.dart';
import 'onboarding_heroes.dart';

/// 首次进入时的简短引导：欢迎、添加音乐文件夹、连接电脑。
///
/// 左右滑动或点「下一步」翻页，各层随手指错开移动；结束时一道回声从按下的
/// 按钮扩散，圈内露出底下的应用。iOS 引导用户从文件导入，Android 和样例
/// 使用设置里的目录列表。只遥控时跳过此步。
///
/// [onDone] 在回声铺满后调用，`true` 表示用户想马上去「互联」连接电脑；
/// [onLeave] 在回声出发时调用，底下的应用可以先恢复动画。
/// [fadeIn] 用于从设置里重看：底色从当前界面上淡入。
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.onDone,
    this.onLeave,
    this.fadeIn = false,
  });

  final ValueChanged<bool> onDone;
  final VoidCallback? onLeave;
  final bool fadeIn;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

enum _Step { welcome, music, link }

class _OnboardingPageState extends State<OnboardingPage>
    with TickerProviderStateMixin {
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final _trace = _part(0, .5, Curves.easeInOutCubic);
  late final _reveal = _part(.3, .62, Motion.emphasized);
  late final _pulse = _part(.48, .86, Curves.linear);
  late final _exit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );
  final _pages = PageController();
  final _root = GlobalKey();
  final _skipKey = GlobalKey();
  final _nextKey = GlobalKey();
  final _linkKey = GlobalKey();
  int _settled = 0;
  Offset? _origin;
  bool _leaving = false;

  CurvedAnimation _part(double begin, double end, Curve curve) =>
      CurvedAnimation(
        parent: _intro,
        curve: Interval(begin, end, curve: curve),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_intro.isDismissed) return;
    if (Motion.reduced(context)) {
      _intro.value = 1;
    } else {
      if (MotionPreference.calmOf(context)) {
        _intro.duration = _intro.duration! * .6;
      }
      _intro.forward();
    }
  }

  @override
  void dispose() {
    for (final a in [_trace, _reveal, _pulse]) {
      a.dispose();
    }
    _intro.dispose();
    _exit.dispose();
    _pages.dispose();
    super.dispose();
  }

  List<_Step> _steps(BuildContext context) => [
    _Step.welcome,
    if (LibraryOverviewScope.maybeOf(context) != null ||
        IosLibraryScope.maybeOf(context) != null)
      _Step.music,
    _Step.link,
  ];

  /// 翻页的实时位置；拖动时是小数。
  double get _page => _pages.hasClients && _pages.position.haveDimensions
      ? _pages.page ?? _settled.toDouble()
      : _settled.toDouble();

  void _goTo(int index) {
    final duration = Motion.of(context, const Duration(milliseconds: 560));
    if (duration == Duration.zero) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(index, duration: duration, curve: Motion.emphasized);
    }
  }

  /// 回声从 [from] 这颗按钮的中心出发；没有按钮（返回手势）时从屏幕中央。
  void _finish(bool openLink, [GlobalKey? from]) {
    if (_leaving) return;
    final root = _root.currentContext?.findRenderObject() as RenderBox?;
    final button = from?.currentContext?.findRenderObject() as RenderBox?;
    if (root != null) {
      _origin = button != null && button.attached
          ? root.globalToLocal(
              button.localToGlobal(button.size.center(Offset.zero)),
            )
          : root.size.center(Offset.zero);
    }
    setState(() => _leaving = true);
    widget.onLeave?.call();
    final duration = Motion.of(context, _exit.duration!);
    if (duration == Duration.zero || root == null) {
      widget.onDone(openLink);
      return;
    }
    _exit
      ..duration = duration
      ..forward().whenCompleteOrCancel(() {
        if (mounted) widget.onDone(openLink);
      });
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final steps = _steps(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _leaving) return;
        final page = _page.round();
        page > 0 ? _goTo(page - 1) : _finish(false);
      },
      child: IgnorePointer(
        ignoring: _leaving,
        child: AnimatedBuilder(
          animation: widget.fadeIn ? Listenable.merge([_intro, _exit]) : _exit,
          child: Material(
            key: _root,
            type: MaterialType.transparency,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _topBar(context),
                  Expanded(
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: steps.length,
                      onPageChanged: (i) {
                        EchoHaptics.selectionClick(context);
                        setState(() => _settled = i);
                      },
                      itemBuilder: (context, i) =>
                          _stepView(context, steps[i], i),
                    ),
                  ),
                  _bottomBar(context, steps.length),
                ],
              ),
            ),
          ),
          builder: (context, page) {
            final origin = _origin;
            final t = _leaving && origin != null
                ? Curves.easeInOutCubic.transform(_exit.value)
                : 0.0;
            // 回声出发后内容跟着淡一些，底色保持不透明，只在圈里透出应用。
            Widget child = ColoredBox(
              color: c.bg,
              child: t > 0 ? Opacity(opacity: 1 - t * .5, child: page) : page,
            );
            final fade = widget.fadeIn
                ? Curves.easeOut.transform((_intro.value / .22).clamp(0, 1))
                : 1.0;
            if (fade < 1) child = Opacity(opacity: fade, child: child);
            if (origin == null || t == 0) return child;
            return LayoutBuilder(
              builder: (context, box) {
                final radius = t * EchoReveal.reach(box.biggest, origin);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipPath(clipper: EchoHole(origin, radius), child: child),
                    CustomPaint(
                      painter: EchoWavefront(
                        center: origin,
                        radius: radius,
                        fade: t,
                        color: c.fg,
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// 进场时各块依次浮上来；[begin] 是在整段进场里出发的位置。
  Widget _rise(double begin, Widget child) => AnimatedBuilder(
    animation: _intro,
    child: child,
    builder: (context, child) {
      final t = Motion.emphasized.transform(
        ((_intro.value - begin) / .4).clamp(0.0, 1.0),
      );
      if (t >= 1) return child!;
      return Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      );
    },
  );

  /// 右上角一直在的「跳过」：浅底胶囊，任何一页都能直接进应用。
  Widget _topBar(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return SizedBox(
      height: 56,
      child: Align(
        alignment: Alignment.centerRight,
        child: _rise(
          .5,
          Pressable(
            key: _skipKey,
            scale: .9,
            onTap: () => _finish(false, _skipKey),
            semanticLabel: l10n.onboardingSkip,
            child: Padding(
              // 点按区域比胶囊大一圈。
              padding: const EdgeInsets.fromLTRB(12, 10, 20, 10),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: c.surfaceHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    l10n.onboardingSkip,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context, int count) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final last = count - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 12, 20, 20),
      child: _rise(
        .6,
        ListenableBuilder(
          listenable: _pages,
          builder: (context, _) {
            final page = _page;
            final atLast = (page - (last - 1)).clamp(0.0, 1.0);
            final onLast = page.round() == last;
            return Row(
              children: [
                // 指示点随翻页连续伸缩。
                for (var i = 0; i < count; i++)
                  Builder(
                    builder: (context) {
                      final t = (1 - (page - i).abs()).clamp(0.0, 1.0);
                      return Container(
                        margin: const EdgeInsets.only(right: 6),
                        width: 5 + 13 * t,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Color.lerp(
                            c.fg3.withValues(alpha: .45),
                            c.fg,
                            t,
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    },
                  ),
                const SizedBox(width: 12),
                // 大字号或长译文时按钮整体缩小，不挤出屏幕。
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 「去连接」随翻到最后一页从主按钮旁边展开。
                          ClipRect(
                            child: Align(
                              alignment: Alignment.centerRight,
                              widthFactor: atLast,
                              child: Opacity(
                                opacity: Curves.easeIn.transform(atLast),
                                child: IgnorePointer(
                                  ignoring: atLast < .5,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 10),
                                    child: SheetButton(
                                      key: _linkKey,
                                      label: l10n.onboardingConnectNow,
                                      onTap: () => _finish(true, _linkKey),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Motion.resize(
                            context,
                            key: _nextKey,
                            child: AnimatedSwitcher(
                              duration: Motion.of(context, Motion.fast),
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.centerRight,
                                children: [...previous, ?current],
                              ),
                              child: SheetButton(
                                key: ValueKey(onLast),
                                primary: true,
                                label: onLast
                                    ? l10n.onboardingStart
                                    : l10n.onboardingNext,
                                onTap: onLast
                                    ? () => _finish(false, _nextKey)
                                    : () => _goTo(page.round() + 1),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _stepView(BuildContext context, _Step step, int index) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final (art, title, detail, below) = switch (step) {
      _Step.welcome => (
        (double _) => EchoHero(
          active: _settled == index && !_leaving,
          trace: _trace,
          reveal: _reveal,
          pulse: _pulse,
        ),
        l10n.onboardingWelcomeTitle,
        l10n.onboardingWelcomeDetail,
        <Widget>[
          _Point(
            Icons.graphic_eq_rounded,
            l10n.onboardingLosslessTitle,
            l10n.onboardingLosslessDetail,
          ),
          _Point(
            Icons.lyrics_outlined,
            l10n.onboardingLyricsTitle,
            l10n.onboardingLyricsDetail,
          ),
          _Point(
            Icons.tune_rounded,
            l10n.onboardingSoundTitle,
            l10n.onboardingSoundDetail,
          ),
        ],
      ),
      _Step.music => (
        (double d) =>
            LibraryHero(active: _settled == index && !_leaving, shift: d),
        l10n.onboardingMusicTitle,
        IosLibraryScope.maybeOf(context) != null
            ? l10n.iosFilesDetail
            : l10n.onboardingMusicDetail,
        <Widget>[
          if (IosLibraryScope.maybeOf(context) case final library?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  IosImportActions(library: library),
                  if (library.index.playable.isNotEmpty)
                    Text(l10n.localTrackCount(library.index.playable.length)),
                ],
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SettingsCard(children: [LibraryFolderList()]),
            ),
        ],
      ),
      _Step.link => (
        (double d) =>
            LinkHero(active: _settled == index && !_leaving, shift: d),
        l10n.onboardingLinkTitle,
        l10n.onboardingLinkDetail,
        <Widget>[
          _Point(
            Icons.settings_remote_outlined,
            l10n.onboardingRemoteTitle,
            l10n.onboardingRemoteDetail,
          ),
          _Point(
            Icons.library_music_outlined,
            l10n.onboardingLibrariesTitle,
            l10n.onboardingLibrariesDetail,
          ),
          _Point(
            Icons.swap_horiz_rounded,
            l10n.onboardingTransferTitle,
            l10n.onboardingTransferDetail,
          ),
          const _GetPro(),
        ],
      ),
    };
    // 第一页的标题和说明等字标描出一半再浮上来。
    final lead = index == 0 ? .38 : 0.0;
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: _pages,
        builder: (context, _) {
          // d：这一页离屏幕正中的距离，-1（右边）到 1（左边）。
          final d = (_page - index).clamp(-1.0, 1.0);
          final width = box.maxWidth;
          // 各层比页面慢一点跟上，越靠后的层落得越远，翻页时错开成景深。
          Widget layer(double lag, double fadeRate, Widget child) {
            final opacity = (1 - d.abs() * fadeRate).clamp(0.0, 1.0);
            return Transform.translate(
              offset: Offset(d * width * lag, 0),
              child: Opacity(opacity: opacity, child: child),
            );
          }

          return SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 插图在每一页同样高，标题也就在同一高度，翻页时像在原地换字。
                  layer(
                    .5,
                    1.2,
                    Transform.scale(
                      scale: 1 - d.abs() * .1,
                      child: SizedBox(
                        height: (box.maxHeight * .3).clamp(140.0, 230.0),
                        child: art(d),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 20),
                        layer(
                          .1,
                          1.4,
                          _rise(
                            lead,
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 28,
                                height: 1.22,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.3,
                                color: c.fg,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        layer(
                          .22,
                          1.6,
                          _rise(
                            lead + .08,
                            Text(
                              detail,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.55,
                                color: c.fg2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  // 下方各行一行比一行落后一点，翻页和进场时像一串回声。
                  for (final (i, row) in below.indexed)
                    layer(
                      .3 + .05 * i,
                      1.6 + .2 * i,
                      _rise(lead + .14 + .06 * i, row),
                    ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 一页里的一条要点：灰底小图标、短标题和一句说明，样式同设置页的行。
class _Point extends StatelessWidget {
  const _Point(this.icon, this.title, this.detail);

  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingTile(icon: icon),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(fontSize: 13, height: 1.4, color: c.fg2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 「连接电脑」一页末尾：电脑端需要 ECHO Pro，点按打开 Steam 商店页。
class _GetPro extends StatelessWidget {
  const _GetPro();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final label = context.l10n.onboardingGetPro;
    return Align(
      alignment: Alignment.centerLeft,
      child: Pressable(
        onTap: () => openWebLink(context, echoSteamUrl),
        semanticLabel: label,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 6, 16, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: c.fg,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: c.fg2),
            ],
          ),
        ),
      ),
    );
  }
}
