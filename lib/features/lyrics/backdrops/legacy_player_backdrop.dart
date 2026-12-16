import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/grain.dart';
import '../lyrics_backdrop.dart';
import '../lyrics_surface.dart';
import '../styles/legacy_lyrics_look.dart';
import '../styles/scrapbook_ink.dart';
import 'artwork_print.dart';
import 'full_cover_surface.dart';
import 'poster_palette.dart';

class LegacyPlayerBackdrop extends LyricsBackdrop {
  const LegacyPlayerBackdrop(this.look);

  final LegacyLyricsLook look;

  @override
  bool get coversPlayer => true;

  @override
  LyricsSurface surface(EchoColors colors, double hue) {
    const white = Color(0xFFFFFFFF);
    final (background, ink, accent, brightness) = switch (look) {
      LegacyLyricsLook.typePoster => (
        PosterPalette.colors(hue).paper,
        PosterPalette.colors(hue).ink,
        PosterPalette.colors(hue).spot,
        Brightness.light,
      ),
      LegacyLyricsLook.scrapbook => (
        ScrapbookInk.paper,
        ScrapbookInk.ink,
        ScrapbookInk.spot,
        Brightness.light,
      ),
      LegacyLyricsLook.grooveSpiral => (
        const Color(0xFF0B0E17),
        const Color(0xFFE9ECF7),
        const Color(0xFFFF7A63),
        Brightness.dark,
      ),
      _ => (const Color(0xFF08080B), white, white, Brightness.dark),
    };
    Color mix(double amount) => Color.lerp(background, ink, amount)!;
    final chrome = EchoColors(
      brightness: brightness,
      bg: background,
      surface: mix(.07),
      surfaceHigh: mix(.14),
      fg: ink,
      fg2: mix(.82),
      fg3: mix(.64),
      line: ink.withValues(alpha: .18),
      hair: ink.withValues(alpha: .28),
      glass: mix(.04).withValues(alpha: .95),
      glassLine: ink.withValues(alpha: .18),
      dockShadow: const Color(0x50000000),
      accent: accent,
    );
    return LyricsSurface(
      ink: ink,
      dim: chrome.fg2,
      accent: accent,
      chrome: chrome,
    );
  }

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) {
    final chrome = surface(scene.colors, scene.hue).chrome!;
    if (look == LegacyLyricsLook.fullCover) {
      return FullCoverSurface(scene: scene);
    }
    final background = switch (look) {
      LegacyLyricsLook.typePoster => CustomPaint(
        painter: _PosterPaper(chrome.bg),
        child: const SizedBox.expand(),
      ),
      LegacyLyricsLook.scrapbook => CustomPaint(
        painter: _GridPaper(),
        child: const SizedBox.expand(),
      ),
      LegacyLyricsLook.grooveSpiral => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -.36),
            radius: .88,
            colors: [Color(0xFF1A2236), Color(0xFF0B0E17)],
          ),
        ),
      ),
      _ => ArtworkPrint(
        look: look,
        cover: scene.cover,
        background: chrome.bg,
        animate: scene.animateArtwork,
        playing: scene.playing,
      ),
    };
    if (!look.isFullBleed) return background;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          background,
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _PrintVeil(look, scene)),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrintVeil extends CustomPainter {
  _PrintVeil(this.look, this.scene) : super(repaint: scene.revealChanges);

  final LegacyLyricsLook look;
  final LyricsBackdropScene scene;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final reveal = (scene.reveal?.call() ?? 1.0).clamp(0.0, 1.0);
    final dim = switch (look) {
      LegacyLyricsLook.pixelMosaic => .68,
      LegacyLyricsLook.contours => .50,
      LegacyLyricsLook.dither => .70,
      _ => .62,
    };
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x58000000), Color(0x00000000), Color(0x62000000)],
        stops: [0, .46, 1],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
    paint
      ..shader = null
      ..color = Colors.black.withValues(alpha: dim * reveal);
    canvas.drawRect(rect, paint);
    if (reveal < 1) {
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.black.withValues(alpha: .78 * (1 - reveal)),
        ],
        stops: const [.38, .8],
      ).createShader(rect);
      canvas.drawRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_PrintVeil old) => old.look != look || old.scene != scene;
}

/// 手帐的方格纸：细格加纸面颗粒。
class _GridPaper extends CustomPainter {
  _GridPaper() : super(repaint: Grain.image);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = ScrapbookInk.paper);
    final line = Paint()
      ..color = ScrapbookInk.soft(.055)
      ..strokeWidth = 1;
    for (var y = 10.5; y < size.height; y += 18) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    for (var x = 6.5; x < size.width; x += 18) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
    Grain.paint(canvas, rect, opacity: .1);
  }

  @override
  bool shouldRepaint(_GridPaper old) => false;
}

/// 海报纸面：底色上压一层细噪点，像印在哑光纸上。
class _PosterPaper extends CustomPainter {
  _PosterPaper(this.paper) : super(repaint: Grain.image);

  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = paper);
    Grain.paint(canvas, rect, opacity: .12);
  }

  @override
  bool shouldRepaint(_PosterPaper old) => old.paper != paper;
}
