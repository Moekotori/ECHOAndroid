import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/echo_reveal.dart';
import '../design/echo_wordmark.dart';
import '../design/motion.dart';
import '../features/backdrop/app_background.dart';
import '../features/settings/settings_controller.dart';

const _height = 32.0;

// O 右缘以前的字母居中，声波留在右侧。
Offset _origin(Size size) {
  final letters = EchoWordmark.ringCenterFor(_height).dx + _height / 2;
  return Offset((size.width - letters) / 2, size.height * .46 - _height / 2);
}

/// 开口很小时，底部导航和上方封面还在遮罩外，不需要提前合成整屏毛玻璃。
class _RevealBounds extends CustomClipper<Rect> {
  const _RevealBounds(this.spread);
  final double spread;

  @override
  Rect getClip(Size size) {
    final ring = _origin(size) + EchoWordmark.ringCenterFor(_height);
    final radius = spread * EchoReveal.reach(size, ring);
    return Rect.fromCircle(
      center: ring,
      radius: radius + 1,
    ).intersect(Offset.zero & size);
  }

  @override
  bool shouldReclip(_RevealBounds old) => old.spread != spread;
}

/// 冷启动时盖在应用上的开场：ECHO 字标逐字描出，声波漾开并亮一下，
/// 随后一道回声从 O 向外扩散，圈内露出已经建好的首页。点按任意处直接扩散。
///
/// 第一帧只有底色，与原生启动页（同色、不带图标）接上；底色从系统明暗
/// 过渡到应用主题，用户在应用里选了与系统不同的深浅色时不会跳一下。
/// 系统或设置关闭动画时不出现。
class LaunchIntro extends StatefulWidget {
  const LaunchIntro({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<LaunchIntro> createState() => _LaunchIntroState();
}

class _LaunchIntroState extends State<LaunchIntro>
    with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 850);

  /// 回声在整段里出发的位置；点按跳过时从这里接着走。
  static const _spread = .7;

  late final _c = AnimationController(vsync: this, duration: _length);
  late final _trace = CurvedAnimation(
    parent: _c,
    curve: const Interval(.04, .5),
  );
  late final _reveal = CurvedAnimation(
    parent: _c,
    curve: const Interval(.3, .66),
  );
  late final _pulse = CurvedAnimation(
    parent: _c,
    curve: const Interval(.5, .86),
  );
  late bool _showing = widget.enabled;
  bool _started = false;
  Widget? _restoredImage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || !_showing) return;
    _started = true;
    if (Motion.reduced(context)) {
      _showing = false;
      return;
    }
    if (MotionPreference.calmOf(context)) _c.duration = _length * .6;
    final settings = SettingsScope.maybeOf(context);
    final background = BackgroundScope.maybeOf(context);
    final name = settings?.text('bgIntroImage') ?? '';
    if (name.isNotEmpty &&
        settings!.flag('showIntroImage') &&
        background != null) {
      _restoredImage = FutureBuilder(
        future: background.files.read(name),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) return const SizedBox.shrink();
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
        },
      );
    }
    _c
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _showing = false;
            _restoredImage = null;
          });
        }
      })
      ..forward();
  }

  /// 跳过时接着从回声扩散走；直接改 value 会让动画停下。
  void _skip() {
    if (_c.value < _spread) _c.forward(from: _spread);
  }

  @override
  void dispose() {
    _trace.dispose();
    _reveal.dispose();
    _pulse.dispose();
    _c.dispose();
    super.dispose();
  }

  /// 回声扩散的进度（已带曲线）：0 还没出发，1 已经铺满。
  double get _spreadT => Curves.easeInOutCubic.transform(
    ((_c.value - _spread) / (1 - _spread)).clamp(0.0, 1.0),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      // 首页随回声从略大处落定；包装一直在，开场结束后不会重建首页。
      AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          // 字标完全盖住首页时仍完成布局，但不画封面、毛玻璃，也不用跑播放动画。
          final visible = !_showing || _c.value >= _spread;
          return TickerMode(
            enabled: visible,
            child: Opacity(
              opacity: visible ? 1 : 0,
              child: ClipRect(
                clipBehavior: _showing ? Clip.hardEdge : Clip.none,
                clipper: _showing ? _RevealBounds(_spreadT) : null,
                child: Transform.scale(
                  scale: _showing ? 1 + .04 * (1 - _spreadT) : 1,
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
      if (_showing)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _skip,
            child: ExcludeSemantics(child: _overlay(context)),
          ),
        ),
    ],
  );

  Widget _overlay(BuildContext context) {
    final c = EchoColors.of(context);
    final system = MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? EchoColors.dark.bg
        : EchoColors.light.bg;
    final wordmark = EchoWordmark(
      color: c.fg,
      height: _height,
      trace: _trace,
      reveal: _reveal,
      pulse: _pulse,
    );
    return LayoutBuilder(
      builder: (context, box) {
        // 字标在屏幕正中略偏上，回声从 O 的圆心出发。
        final screen = box.biggest;
        final origin = _origin(screen);
        final ring = origin + EchoWordmark.ringCenterFor(_height);
        final reach = EchoReveal.reach(screen, ring);
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final spread = _spreadT;
            final radius = spread * reach;
            final bg = Color.lerp(
              system,
              c.bg,
              Curves.easeOut.transform((t / .2).clamp(0.0, 1.0)),
            )!;
            return Stack(
              children: [
                Positioned.fill(
                  child: ClipPath(
                    clipper: EchoHole(ring, radius),
                    clipBehavior: radius > 0 ? Clip.antiAlias : Clip.none,
                    child: ColoredBox(
                      color: bg,
                      child: Stack(
                        children: [
                          if (_restoredImage case final image?)
                            Positioned.fill(
                              child: Opacity(opacity: .45, child: image),
                            ),
                          Positioned(
                            left: origin.dx,
                            top: origin.dy,
                            child: Opacity(
                              opacity: 1 - spread * .6,
                              child: wordmark,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (spread > 0 && spread < 1)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: EchoWavefront(
                        center: ring,
                        radius: radius,
                        fade: spread,
                        color: c.fg,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
