import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/spring_chime/art.dart';
import '../../design/spring_chime/companion.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'spring_panorama.dart';

// 顺序对应 PC theme/decor/melody/gesture.rs 的九格贴纸。
enum _Reply { pat, stroke, poke, listen, affection, luck, peace, wish, joy }

class SpringBanner extends StatefulWidget {
  const SpringBanner({super.key, this.onOpenPlayer});
  final VoidCallback? onOpenPlayer;

  @override
  State<SpringBanner> createState() => _SpringBannerState();
}

class _SpringBannerState extends State<SpringBanner>
    with SingleTickerProviderStateMixin {
  late final _response = AnimationController(vsync: this)
    ..addListener(_selectPose)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _clear();
    });
  final _pose = ValueNotifier(0);
  late final _badgeOpacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 8),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 82),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 10),
  ]).animate(_response);

  Timer? _timer, _blinkTimer, _combo;
  _Reply? _reply;
  int _fortune = 0, _taps = 0, _beat = 0;
  int? _eyes;
  Offset _origin = Offset.zero;
  bool _playing = false, _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    final still =
        Motion.reduced(context) ||
        MotionPreference.calmOf(context) ||
        MediaQuery.highContrastOf(context);
    if (!visible || still != _still) {
      _timer?.cancel();
      _combo?.cancel();
      _response.stop();
      _taps = 0;
      _reply = null;
    }
    _still = still;
    final playing =
        context
            .dependOnInheritedWidgetOfExactType<PlayerScope>()
            ?.notifier
            ?.playing ??
        false;
    _playing = playing && !_still && visible;
    _scheduleBlink();
  }

  // 只在眨眼的几个关键帧更新，暂停和离屏时不计时。
  void _scheduleBlink() {
    if (!_playing || _reply != null) {
      _blinkTimer?.cancel();
      _blinkTimer = null;
      _eyes = null;
      return;
    }
    if (_blinkTimer != null) return;
    const gaps = [1680, 3924, 134, 4634, 3964];
    final step = _beat % 4;
    final delay = step == 0 ? gaps[_beat ~/ 4] : [0, 38, 83, 65][step];
    _blinkTimer = Timer(Duration(milliseconds: delay), () {
      _blinkTimer = null;
      setState(() {
        _eyes = const [0, 1, 0, null][step];
        if (++_beat == 20) _beat = 4;
      });
      _scheduleBlink();
    });
  }

  void _clear() {
    setState(() {
      _reply = null;
      _taps = 0;
      _scheduleBlink();
    });
  }

  void _touch(
    Offset point,
    Size size, {
    required bool wide,
    bool hold = false,
  }) {
    final u = point.dx / size.width, v = point.dy / size.height;
    // 两幅图中的人物都映射到 PC 的 620 × 620 局部坐标。
    final x = wide
        ? (u * 1536 - 712) * 620 / 824
        : (u * 1536 - 904) * 620 / 638;
    final y = wide ? v * 620 : (v * 562 + 25) * 620 / 638;
    final fruit = x >= 452 && x < 613 && y >= 481 && y < 618;
    final charm = wide
        ? u >= .408 && u < .507 && v >= .29 && v < .706
        : u >= .537 && u < .624 && v >= .27 && v < .79;
    final gift =
        x > 108 && x < 307 && y > 330 && y < 531 && (y > 366 || x < 225);
    final phones =
        (x > 417 && x < 565 && y > 100 && y < 353) ||
        (x > 106 && x < 196 && y > 237 && y < 333);
    final dx = (x - 316) / 224, dy = (y - 218) / 168;
    final face = !fruit && !charm && !gift && !phones && dx * dx + dy * dy <= 1;
    final hair = face && y < 227;
    final cheek = face && y >= 227 && y < 365;
    _combo?.cancel();
    if ((hair || cheek) && !hold) {
      _taps = _taps % 3 + 1;
      _combo = Timer(const Duration(milliseconds: 1150), () => _taps = 0);
    } else {
      _taps = 0;
    }
    final reply = fruit
        ? _Reply.luck
        : phones
        ? _Reply.listen
        : hold && (hair || cheek)
        ? _Reply.stroke
        : _taps >= 3
        ? _Reply.affection
        : hair
        ? _Reply.pat
        : cheek
        ? _Reply.poke
        : _Reply.values[_Reply.luck.index + _fortune++ % 4];
    _timer?.cancel();
    _response.stop();
    setState(() {
      _origin = Offset(u, v);
      _reply = reply;
      _scheduleBlink();
    });
    final duration = Duration(milliseconds: reply.index >= 5 ? 2640 : 2160);
    if (_still) {
      _selectPose();
      _timer = Timer(duration, _clear);
    } else {
      _response.duration = duration;
      _response.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _blinkTimer?.cancel();
    _combo?.cancel();
    _response.dispose();
    _pose.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sheet = EchoColors.of(context).isDark ? 'lantern' : 'peach';
    final open = widget.onOpenPlayer;
    final screen = MediaQuery.sizeOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1260),
          child: LayoutBuilder(
            builder: (context, box) {
              final wide =
                  open != null &&
                  box.maxWidth >= 640 &&
                  screen.height >= 560 &&
                  MediaQuery.textScalerOf(context).scale(16) <= 21;
              final scene = _scene(sheet, wide: wide);
              return ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: wide
                    ? SizedBox(
                        width: box.maxWidth,
                        height: (box.maxWidth * 504 / 1536).clamp(
                          0.0,
                          screen.height * .36,
                        ),
                        child: SpringPanorama(scene: scene, onOpenPlayer: open),
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: AspectRatio(
                          aspectRatio: 1536 / 562,
                          child: scene,
                        ),
                      ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _scene(String sheet, {required bool wide}) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final faceLeft = w * (wide ? 7 / 12 : .625);
      return Semantics(
        button: true,
        label: context.l10n.themePresetSpringChime,
        onTap: () => _touch(
          Offset(w * (wide ? .45 : .58), h * .48),
          box.biggest,
          wide: wide,
        ),
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _touch(d.localPosition, box.biggest, wide: wide),
          onLongPressStart: (d) =>
              _touch(d.localPosition, box.biggest, wide: wide, hold: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              SpringArt(
                wide ? 'spring-greetings' : 'spring-scroll',
                night: wide ? 'lantern-night' : 'moon-scroll',
                fit: BoxFit.fill,
              ),
              if (_eyes case final eyes?)
                _cell(
                  '$sheet-smile',
                  faceLeft,
                  h * .25,
                  w / 3,
                  h / 2,
                  eyes * 512,
                  wide ? 0 : 412,
                  412,
                  824,
                ),
              if (_reply case final reply?)
                _reaction(reply, sheet, w, h, faceLeft, wide: wide),
            ],
          ),
        ),
      );
    },
  );

  // 只有格子变化时才重建表情；其余时间只重绘粒子和贴纸的透明度。
  void _selectPose() {
    final t = _still ? .35 : _response.value;
    _pose.value = switch (_reply) {
      _Reply.pat when t < .1 || t > .76 => 5,
      _Reply.stroke => 5,
      _Reply.poke when t < .46 => 1,
      _Reply.listen when (t * 11).floor() % 3 != 2 => 4,
      _Reply.affection => 3,
      _Reply.luck ||
      _Reply.peace ||
      _Reply.wish ||
      _Reply.joy when t < .63 => 2,
      _ => 0,
    };
  }

  Widget _reaction(
    _Reply reply,
    String sheet,
    double w,
    double h,
    double faceLeft, {
    required bool wide,
  }) {
    final asset = '$sheet-replies';
    final badge = w * (wide ? .286 : .32);
    final effect = switch (reply) {
      _Reply.listen => Icons.music_note_rounded,
      _Reply.pat ||
      _Reply.stroke ||
      _Reply.poke ||
      _Reply.affection => Icons.favorite_rounded,
      _ => null,
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _pose,
          builder: (_, pose, _) => _cell(
            asset,
            faceLeft,
            h * (.25 + 64 / 824),
            w / 3,
            h * 256 / 824,
            pose % 3 * 512,
            (pose ~/ 3 * 2 + (wide ? 0 : 1)) * 256,
            256,
            1536,
          ),
        ),
        if (!_still)
          RepaintBoundary(
            child: CustomPaint(
              painter: SpringBurst(_response, _origin, glyph: effect),
            ),
          ),
        _cell(
          asset,
          w * (wide ? .668 : .632) - badge,
          h * (wide ? .036 : .004),
          badge,
          badge * 168 / 512,
          reply.index % 3 * 512,
          1024 + reply.index ~/ 3 * 168,
          168,
          1536,
          opacity: _still ? const AlwaysStoppedAnimation(1) : _badgeOpacity,
        ),
      ],
    );
  }

  // 表情图集的每格宽 512。窄版脸部在奇数行，祝福从第 1024 像素起。
  Widget _cell(
    String asset,
    double left,
    double top,
    double width,
    double height,
    int x,
    int y,
    int cellHeight,
    int atlasHeight, {
    Animation<double> opacity = const AlwaysStoppedAnimation(1),
  }) => Positioned(
    left: left,
    top: top,
    width: width,
    height: height,
    child: FadeTransition(
      opacity: opacity,
      child: ClipRect(
        child: Stack(
          children: [
            Positioned(
              left: -x * width / 512,
              top: -y * height / cellHeight,
              width: width * 3,
              height: height * atlasHeight / cellHeight,
              child: SpringArt(asset, fit: BoxFit.fill),
            ),
          ],
        ),
      ),
    ),
  );
}
