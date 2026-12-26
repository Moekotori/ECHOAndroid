import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'background_looks.dart';

/// 一项可调的背景参数。[origin] 是滑块填充的起点：亮度、饱和度从原样（1）
/// 向两边填，看得出偏了多少；其余从最小值填。
typedef _Tone = ({
  String key,
  IconData icon,
  String Function(AppLocalizations) label,
  double min,
  double max,
  int divisions,
  double origin,
});

final List<_Tone> _tones = [
  (
    key: 'bgBlur',
    icon: Icons.blur_on_rounded,
    label: (l) => l.backgroundBlur,
    min: 0,
    max: 1,
    divisions: 20,
    origin: 0,
  ),
  (
    key: 'bgBrightness',
    icon: Icons.wb_sunny_outlined,
    label: (l) => l.backgroundBrightness,
    min: .3,
    max: 1.3,
    divisions: 20,
    origin: 1,
  ),
  (
    key: 'bgSaturation',
    icon: Icons.palette_outlined,
    label: (l) => l.backgroundSaturation,
    min: 0,
    max: 2,
    divisions: 20,
    origin: 1,
  ),
  (
    key: 'bgVeil',
    icon: Icons.layers_outlined,
    label: (l) => l.backgroundVeil,
    min: 0,
    max: .9,
    divisions: 18,
    origin: 0,
  ),
  (
    key: 'bgCardTint',
    icon: Icons.style_outlined,
    label: (l) => l.backgroundCardTint,
    min: 0,
    max: 1,
    divisions: 20,
    origin: 0,
  ),
];

String _percent(double v) => '${(v * 100).round()}%';

/// 「微调」卡片：上面一排五项参数（图标、名称、当前值），点哪项下面就是哪项的滑块。
/// 一次只露一条滑块，整块不高，调的时候上面的小样还在视野里。
/// 滑块上的细刻线是默认值，双击滑块回到默认；偏离默认时右下角出现「恢复默认」。
class BackgroundTunePanel extends StatefulWidget {
  const BackgroundTunePanel({super.key});

  @override
  State<BackgroundTunePanel> createState() => _BackgroundTunePanelState();
}

class _BackgroundTunePanelState extends State<BackgroundTunePanel> {
  var _selected = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final settings = SettingsScope.of(context);
    final tone = _tones[_selected];
    final fallback = backgroundToneDefaults[tone.key]! as double;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (var i = 0; i < _tones.length; i++)
                Expanded(
                  child: _ToneTab(
                    icon: _tones[i].icon,
                    label: _tones[i].label(l10n),
                    value: _percent(settings.number(_tones[i].key)),
                    selected: i == _selected,
                    onTap: () {
                      if (i == _selected) return;
                      EchoHaptics.selectionClick(context);
                      setState(() => _selected = i);
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: _ToneSlider(
              key: ValueKey(tone.key),
              value: settings.number(tone.key),
              min: tone.min,
              max: tone.max,
              divisions: tone.divisions,
              origin: tone.origin,
              fallback: fallback,
              label: tone.label(l10n),
              onChanged: (v) => settings.set(tone.key, v),
            ),
          ),
          // 没改过时不占位，卡片底边和滑块保持匀称的留白。
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: backgroundToneChanged(settings)
                  ? Align(
                      key: const ValueKey('reset'),
                      alignment: Alignment.centerRight,
                      child: Pressable(
                        scale: .94,
                        semanticLabel: l10n.backgroundTuneReset,
                        onTap: () => settings.setAll(backgroundToneDefaults),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            l10n.backgroundTuneReset,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: c.fg2,
                            ),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox(
                      key: ValueKey('none'),
                      width: double.infinity,
                      height: 8,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToneTab extends StatelessWidget {
  const _ToneTab({
    required this.icon,
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String label, value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fast = Motion.of(context, Motion.fast);
    return Pressable(
      scale: .92,
      onTap: onTap,
      semanticLabel: '$label $value',
      child: Semantics(
        selected: selected,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              // 选中项的图标落在一枚淡淡的圆底上，其余只是线稿。
              AnimatedContainer(
                duration: fast,
                curve: Motion.emphasized,
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? c.fg.withValues(alpha: c.isDark ? .14 : .08)
                      : c.fg.withValues(alpha: 0),
                ),
                child: Icon(icon, size: 21, color: selected ? c.fg : c.fg2),
              ),
              const SizedBox(height: 5),
              AnimatedDefaultTextStyle(
                duration: fast,
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  color: selected ? c.fg : c.fg2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
                child: Text(label, maxLines: 1, overflow: TextOverflow.fade),
              ),
              Text(
                value,
                style: TextStyle(
                  fontSize: 11,
                  height: 15 / 11,
                  color: c.fg3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 细轨滑块：填充从 [origin] 画到当前值，[fallback] 处一道刻线；
/// 拖动或点按定位并吸附到刻度，经过默认值时轻震一下，双击回到默认。
class _ToneSlider extends StatefulWidget {
  const _ToneSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.origin,
    required this.fallback,
    required this.label,
    required this.onChanged,
  });
  final double value, min, max, origin, fallback;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;

  static const _thumb = 11.0;

  @override
  State<_ToneSlider> createState() => _ToneSliderState();
}

class _ToneSliderState extends State<_ToneSlider> {
  bool _dragging = false;

  double get value => widget.value;
  double get min => widget.min;
  double get max => widget.max;
  double get fallback => widget.fallback;
  int get divisions => widget.divisions;
  ValueChanged<double> get onChanged => widget.onChanged;
  static const _thumb = _ToneSlider._thumb;

  void _drag(bool on) {
    if (on != _dragging) setState(() => _dragging = on);
  }

  double _snap(double t) {
    final step = (t.clamp(0.0, 1.0) * divisions).round();
    return min + (max - min) * step / divisions;
  }

  void _seek(Offset local, double width) {
    final track = width - _thumb * 2;
    final next = _snap((local.dx - _thumb) / track);
    if ((next - value).abs() < 1e-9) return;
    if ((next - fallback).abs() < 1e-9) EchoHaptics.selectionClick(context);
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final step = (max - min) / divisions;
    return Semantics(
      slider: true,
      label: widget.label,
      value: _percent(value),
      increasedValue: _percent((value + step).clamp(min, max)),
      decreasedValue: _percent((value - step).clamp(min, max)),
      onIncrease: () => onChanged((value + step).clamp(min, max)),
      onDecrease: () => onChanged((value - step).clamp(min, max)),
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _seek(d.localPosition, box.maxWidth),
          onHorizontalDragStart: (d) {
            _drag(true);
            _seek(d.localPosition, box.maxWidth);
          },
          onHorizontalDragUpdate: (d) => _seek(d.localPosition, box.maxWidth),
          onHorizontalDragEnd: (_) => _drag(false),
          onHorizontalDragCancel: () => _drag(false),
          onDoubleTap: () {
            if ((value - fallback).abs() > 1e-9) {
              EchoHaptics.selectionClick(context);
              onChanged(fallback);
            }
          },
          child: SizedBox(
            height: 36,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: (value - min) / (max - min)),
              duration: Motion.of(context, Motion.fast),
              curve: Motion.emphasized,
              builder: (context, t, _) => Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SliderPainter(
                        t: t,
                        origin: (widget.origin - min) / (max - min),
                        mark: (fallback - min) / (max - min),
                        c: c,
                      ),
                    ),
                  ),
                  // 拖动时滑块上方浮出当前值。
                  Positioned(
                    left: _thumb + (box.maxWidth - _thumb * 2) * t - 24,
                    width: 48,
                    bottom: 36 - 2,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: Motion.of(context, Motion.fast),
                        opacity: _dragging ? 1 : 0,
                        child: AnimatedSlide(
                          duration: Motion.of(context, Motion.fast),
                          curve: Motion.emphasized,
                          offset: Offset(0, _dragging ? 0 : .3),
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: c.fg,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                child: Text(
                                  _percent(value),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.bg,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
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
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.t,
    required this.origin,
    required this.mark,
    required this.c,
  });
  final double t, origin, mark;
  final EchoColors c;

  @override
  void paint(Canvas canvas, Size size) {
    const r = _ToneSlider._thumb;
    final y = size.height / 2;
    final left = r, right = size.width - r;
    double x(double v) => left + (right - left) * v;
    final track = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4;
    canvas.drawLine(
      Offset(left, y),
      Offset(right, y),
      track..color = c.fg.withValues(alpha: c.isDark ? .16 : .1),
    );
    if ((t - origin).abs() > .001) {
      canvas.drawLine(
        Offset(x(origin), y),
        Offset(x(t), y),
        track..color = c.fg,
      );
    }
    // 默认值的刻线：起点就是默认值时不画，免得和轨道端头挤在一起。
    if (mark > .001 && mark < .999) {
      canvas.drawLine(
        Offset(x(mark), y - 7),
        Offset(x(mark), y + 7),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2
          ..color = c.fg.withValues(alpha: .28),
      );
    }
    final center = Offset(x(t), y);
    canvas.drawCircle(
      center.translate(0, 1.5),
      r,
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawCircle(
      center,
      r - .5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x14000000),
    );
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      old.t != t || old.origin != origin || old.mark != mark || old.c != c;
}
