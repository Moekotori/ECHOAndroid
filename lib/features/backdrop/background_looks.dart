import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'app_background.dart';
import 'background_render.dart';

/// 自定义背景的一键风格：只写模糊、亮度、饱和度三项，遮罩和卡片渐变不动。
/// 取值落在设置页滑块的刻度上，套用后滑块正好停在格子里。
typedef BackgroundLook = ({
  String Function(AppLocalizations) label,
  double blur,
  double brightness,
  double saturation,
});

final List<BackgroundLook> backgroundLooks = [
  (
    label: (l) => l.backgroundLookOriginal,
    blur: 0,
    brightness: 1,
    saturation: 1,
  ),
  (
    label: (l) => l.backgroundLookSoft,
    blur: .25,
    brightness: 1.05,
    saturation: .8,
  ),
  (
    label: (l) => l.backgroundLookFrost,
    blur: .65,
    brightness: 1,
    saturation: 1.2,
  ),
  (
    label: (l) => l.backgroundLookDim,
    blur: .15,
    brightness: .65,
    saturation: .9,
  ),
  (
    label: (l) => l.backgroundLookPale,
    blur: .4,
    brightness: 1.15,
    saturation: .6,
  ),
];

/// 背景调整的默认值，「恢复默认」用。
const backgroundToneDefaults = <String, Object>{
  'bgBlur': 0.0,
  'bgBrightness': 1.0,
  'bgSaturation': 1.0,
  'bgVeil': .25,
  'bgCardTint': .5,
};

bool backgroundToneChanged(SettingsController s) => backgroundToneDefaults
    .entries
    .any((e) => (s.number(e.key) - (e.value as double)).abs() > .001);

Map<String, Object> _valuesOf(BackgroundLook look) => {
  'bgBlur': look.blur,
  'bgBrightness': look.brightness,
  'bgSaturation': look.saturation,
};

bool _matches(BackgroundLook look, SettingsController s) =>
    (s.number('bgBlur') - look.blur).abs() < .01 &&
    (s.number('bgBrightness') - look.brightness).abs() < .01 &&
    (s.number('bgSaturation') - look.saturation).abs() < .01;

/// 一排风格小样：用用户自己的图和取景，按各风格的模糊与调色画成竖幅缩略图。
class BackgroundLooksRow extends StatelessWidget {
  const BackgroundLooksRow({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final settings = SettingsScope.of(context);
    final background = BackgroundScope.of(context);
    final source = background.source;
    final screen = MediaQuery.sizeOf(context);
    final aspect = screen.isEmpty ? 9 / 19.5 : screen.width / screen.height;
    final crop = source == null
        ? Rect.zero
        : normalizeCrop(
            background.crop,
            Size(source.width.toDouble(), source.height.toDouble()),
            aspect,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final look in backgroundLooks)
            Flexible(
              child: _LookTile(
                label: look.label(l10n),
                selected: _matches(look, settings),
                onTap: () => settings.setAll(_valuesOf(look)),
                thumb: AspectRatio(
                  aspectRatio: aspect,
                  child: source == null
                      ? ColoredBox(color: c.surfaceHigh)
                      : RepaintBoundary(
                          child: CustomPaint(
                            painter: _LookPainter(
                              source: source,
                              crop: crop,
                              look: look,
                              screenWidth: screen.width,
                            ),
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LookTile extends StatelessWidget {
  const _LookTile({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.thumb,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget thumb;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    const radius = 12.0;
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: Semantics(
        selected: selected,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 60),
                // 选中的那格浮起一点、描一圈细环，其余略小略淡，像一排摊开的卡片。
                child: AnimatedScale(
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.springOf(context),
                  scale: selected ? 1 : .92,
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.fast),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius + 3),
                      border: Border.all(
                        color: selected ? c.fg : c.fg.withValues(alpha: 0),
                        width: 1.4,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: c.dockShadow.withValues(
                            alpha: selected ? c.dockShadow.a : 0,
                          ),
                          blurRadius: 16,
                          spreadRadius: -6,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: AnimatedOpacity(
                      duration: Motion.of(context, Motion.fast),
                      opacity: selected ? 1 : .82,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius - 1),
                        child: thumb,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 7),
              AnimatedDefaultTextStyle(
                duration: Motion.of(context, Motion.fast),
                style: TextStyle(
                  fontSize: 12,
                  color: selected ? c.fg : c.fg2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
                child: Text(label, maxLines: 1, overflow: TextOverflow.fade),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 按风格画一张缩略图：模糊按缩略图与屏幕的宽度比缩小，看起来和整屏一致。
class _LookPainter extends CustomPainter {
  _LookPainter({
    required this.source,
    required this.crop,
    required this.look,
    required this.screenWidth,
  });
  final ui.Image source;
  final Rect crop;
  final BackgroundLook look;
  final double screenWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(
      crop.left * source.width,
      crop.top * source.height,
      crop.width * source.width,
      crop.height * source.height,
    );
    final sigma =
        look.blur * 30 * size.width / (screenWidth <= 0 ? 390 : screenWidth);
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = ColorFilter.matrix(
        toneMatrix(look.brightness, look.saturation),
      );
    if (sigma > .2) {
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.clamp,
      );
    }
    canvas.drawImageRect(source, src, Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(_LookPainter old) =>
      old.source != source ||
      old.crop != crop ||
      old.look != look ||
      old.screenWidth != screenWidth;
}
