import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../lyrics_backdrop.dart';
import '../lyrics_surface.dart';
import 'aurora_backdrop.dart';

enum RetroPlayerLook { immersive, sleeve, metro, terminal }

/// The original player styles apply their palette to both pages.
class RetroPlayerBackdrop extends LyricsBackdrop {
  const RetroPlayerBackdrop(this.look);

  final RetroPlayerLook look;

  static const _sleeve = EchoColors(
    brightness: Brightness.light,
    bg: Color(0xFFFAF7F2),
    surface: Color(0xFFF0EBE4),
    surfaceHigh: Color(0xFFE9E1D8),
    fg: Color(0xFF242830),
    fg2: Color(0xFF656269),
    fg3: Color(0xFF79747A),
    line: Color(0x20242832),
    hair: Color(0x30242832),
    glass: Color(0xEDF8F5F0),
    glassLine: Color(0x20242832),
    dockShadow: Color(0x24242832),
    accent: Color(0xFF78364B),
  );

  static const _metro = EchoColors(
    brightness: Brightness.light,
    bg: Color(0xFFF9F7F1),
    surface: Color(0xFFEEEAE2),
    surfaceHigh: Color(0xFFE9DFD8),
    fg: Color(0xFF292224),
    fg2: Color(0xFF5F5356),
    fg3: Color(0xFF78686B),
    line: Color(0x25292224),
    hair: Color(0x35292224),
    glass: Color(0xEDF9F7F1),
    glassLine: Color(0x25292224),
    dockShadow: Color(0x24292224),
    accent: Color(0xFFA9253D),
  );

  static const _terminal = EchoColors(
    brightness: Brightness.dark,
    bg: Color(0xFF060A07),
    surface: Color(0xFF122016),
    surfaceHigh: Color(0xFF23382A),
    fg: Color(0xFFD0F9D8),
    fg2: Color(0xFFA1C8A9),
    fg3: Color(0xFF7FA58A),
    line: Color(0x487BF69C),
    hair: Color(0x607BF69C),
    glass: Color(0xED122016),
    glassLine: Color(0x607BF69C),
    dockShadow: Color(0x66000000),
    accent: Color(0xFF7CFF9B),
  );

  @override
  bool get coversPlayer => true;

  @override
  LyricsSurface surface(EchoColors colors, double hue) {
    final chrome = switch (look) {
      RetroPlayerLook.immersive => AuroraBackdrop.chrome,
      RetroPlayerLook.sleeve => _sleeve,
      RetroPlayerLook.metro => _metro,
      RetroPlayerLook.terminal => _terminal,
    };
    return LyricsSurface(
      ink: chrome.fg,
      dim: chrome.fg2,
      accent: chrome.tintInk(hue),
      chrome: chrome,
    );
  }

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) {
    final chrome = surface(scene.colors, scene.hue).chrome!;
    return switch (look) {
      RetroPlayerLook.immersive => Stack(
        fit: StackFit.expand,
        children: [
          const AuroraBackdrop().build(context, scene),
          IgnorePointer(child: CustomPaint(painter: _ImmersiveVeil(scene))),
        ],
      ),
      RetroPlayerLook.terminal => ColoredBox(
        color: chrome.bg,
        child: const CustomPaint(painter: _PhosphorScanlines()),
      ),
      _ => ColoredBox(color: chrome.bg),
    };
  }
}

class _ImmersiveVeil extends CustomPainter {
  _ImmersiveVeil(this.scene) : super(repaint: scene.revealChanges);

  final LyricsBackdropScene scene;

  @override
  void paint(Canvas canvas, Size size) {
    final reveal = (scene.reveal?.call() ?? 1.0).clamp(0.0, 1.0);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.black.withValues(alpha: .24 * reveal),
    );
  }

  @override
  bool shouldRepaint(_ImmersiveVeil old) => scene != old.scene;
}

class _PhosphorScanlines extends CustomPainter {
  const _PhosphorScanlines();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = const RadialGradient(
        radius: .75,
        colors: [Colors.transparent, Color(0x73000000)],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
    paint
      ..shader = null
      ..color = const Color(0x38000000)
      ..strokeWidth = 1;
    final lines = Path();
    for (var y = 0.0; y < size.height; y += 3) {
      lines
        ..moveTo(0, y)
        ..lineTo(size.width, y);
    }
    canvas.drawPath(lines, paint..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_PhosphorScanlines old) => false;
}
