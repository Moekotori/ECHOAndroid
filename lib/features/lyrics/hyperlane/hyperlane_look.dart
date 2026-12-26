import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../l10n/localization.dart';
import '../backdrops/cover_palette.dart';
import '../lyrics_surface.dart';

/// 与桌面版 Hyperlane SP 的三种背景同名。
enum HyperlaneSpMode {
  tunnel,
  glass,
  echo;

  static const key = 'hyperlaneSpMode';
  static HyperlaneSpMode parse(String? name) =>
      values.asNameMap()[name] ?? tunnel;

  HyperlaneSpMode get next => values[(index + 1) % values.length];
}

/// 与 ECHO GPUI 的 Style::id 一致。翻译只在样式页和设置摘要里使用。
enum HyperlaneLook {
  hyperlaneSp,
  starflow,
  prismFlip,
  mirrorPulse;

  static final byId = values.asNameMap();

  String label(AppLocalizations l10n) => switch (this) {
    hyperlaneSp => 'Hyperlane SP',
    starflow => l10n.lyricsStarflow,
    prismFlip => l10n.lyricsPrismFlip,
    mirrorPulse => l10n.lyricsMirrorPulse,
  };

  String detail(AppLocalizations l10n) => switch (this) {
    hyperlaneSp => l10n.lyricsHyperlaneSpDetail,
    starflow => l10n.lyricsStarflowDetail,
    prismFlip => l10n.lyricsPrismFlipDetail,
    mirrorPulse => l10n.lyricsMirrorPulseDetail,
  };
}

/// 画廊与正式舞台使用同一张小图取色。请求返回时忽略已经切走的样式或歌曲。
mixin HyperlanePalette<T extends StatefulWidget> on State<T> {
  (HyperlaneLook, CoverArt)? _source;
  late HyperlaneInk _ink;

  HyperlaneInk inkFor(HyperlaneLook look, CoverArt cover) {
    final source = (look, cover);
    if (_source != source) {
      _source = source;
      _ink = HyperlaneInk(look, cover.hue);
      CoverPalette.fromThumbnail(cover).then((palette) {
        if (!mounted || _source != source || palette == null) return;
        setState(() => _ink = HyperlaneInk(look, cover.hue, palette));
      });
    }
    return _ink;
  }
}

/// 沿用桌面端 hyperflip 和 hyperlane 的封面色与点缀色关系。
@immutable
class HyperlaneInk {
  HyperlaneInk(HyperlaneLook look, double hue, [List<Color>? palette]) {
    final lead = palette == null
        ? HSLColor.fromAHSL(1, hue, .72, .5)
        : HSLColor.fromColor(palette.first);
    final h = lead.hue;
    final second =
        palette
            ?.map(HSLColor.fromColor)
            .where((c) {
              final distance = (c.hue - h).abs();
              return distance >= 36 && distance <= 324;
            })
            .firstOrNull
            ?.hue ??
        (h + 54) % 360;
    final sat = (.38 + lead.saturation * .7).clamp(.0, .94);
    Color tint(double hue, double light) =>
        HSLColor.fromAHSL(1, hue % 360, sat, light).toColor();
    Color mix(int color, Color other, double amount) =>
        Color.lerp(Color(color), other, amount)!;
    final sp = look == HyperlaneLook.hyperlaneSp;
    final warm = h < 70 || h > 315;
    final edge = warm ? h : second;
    gold = mix(0xffffdf91, tint(edge, .80), warm ? .36 : .09);
    if (sp) {
      // SP 的光轨、波面和暗部取自同一张封面。灰阶封面使用银蓝色。
      final silver = lead.saturation < .18;
      final third = h + ((second - h) % 360 < 180 ? -36 : 36);
      shade = silver
          ? const Color(0xff080c17)
          : HSLColor.fromAHSL(1, h, .48, .057).toColor();
      aura = silver ? const Color(0xff738ab8) : tint(h, .54);
      rim = silver ? const Color(0xff91c8cf) : tint(third, .68);
      blue = silver
          ? const Color(0xffd1e9ff)
          : Color.lerp(tint(h, .75), rim, .65)!;
      violet = silver ? const Color(0xffc4b6e8) : tint(second, .70);
      pink = violet;
    } else {
      shade = mix(0xff090a21, tint(h, .095), .44);
      aura = tint(h, .56);
      rim = tint(second, .64);
      pink = mix(0xffff79ba, tint(edge, .69), warm ? .58 : .17);
      blue = mix(0xff75eaff, tint(h, .72), .31);
      violet = mix(0xffb89bff, tint(second, .71), .31);
    }
    rail = LinearGradient(
      colors: switch (look) {
        HyperlaneLook.starflow => [pink, gold],
        HyperlaneLook.hyperlaneSp => [violet, blue],
        _ => [blue, violet, pink],
      },
    );
    surface = LyricsSurface(
      ink: const Color(0xfffffcff),
      dim: const Color(0xaadce3fa),
      accent: switch (look) {
        HyperlaneLook.starflow => gold,
        HyperlaneLook.mirrorPulse => violet,
        _ => blue,
      },
    );
  }

  late final Color shade, aura, rim, gold, pink, blue, violet;
  late final LinearGradient rail;
  late final LyricsSurface surface;
}
