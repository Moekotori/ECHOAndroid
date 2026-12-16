import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';

import '../../library/track.dart';
import '../backdrops/retro_player_backdrop.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';

class RetroPlayerLyrics extends LyricsStyle {
  const RetroPlayerLyrics(this.look);

  static const immersive = '沉浸风格';
  static const sleeve = '唱片内页';
  static const metro = '地铁线路';
  static const terminal = '终端';

  final RetroPlayerLook look;

  @override
  String get name => switch (look) {
    RetroPlayerLook.immersive => immersive,
    RetroPlayerLook.sleeve => sleeve,
    RetroPlayerLook.metro => metro,
    RetroPlayerLook.terminal => terminal,
  };

  @override
  RetroPlayerBackdrop get backdrop => RetroPlayerBackdrop(look);

  /// 地铁线路（`player/metro_player.dart`）和终端（`player/phosphor_player.dart`）
  /// 接管整个播放页，没有单独的歌词页。
  @override
  bool get ownsPlayer =>
      look == RetroPlayerLook.metro || look == RetroPlayerLook.terminal;

  @override
  LyricsPreviewTone? previewTone(EchoColors colors, double hue) {
    if (!ownsPlayer) return null;
    final surface = backdrop.surface(colors, hue);
    return (background: surface.chrome!.bg, surface: surface);
  }

  @override
  bool get lineOnCover => true;

  @override
  double get anchor => .37;

  @override
  double rowExtent(double fontSize) => switch (look) {
    RetroPlayerLook.immersive || RetroPlayerLook.sleeve => fontSize * 2.8,
    RetroPlayerLook.metro || RetroPlayerLook.terminal => fontSize * 2.55 + 10,
  };

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        inherit: false,
        fontSize: switch (look) {
          RetroPlayerLook.immersive => fontSize + 5,
          RetroPlayerLook.sleeve => fontSize,
          RetroPlayerLook.metro => fontSize * .9,
          RetroPlayerLook.terminal => fontSize * .86,
        },
        height: look == RetroPlayerLook.sleeve ? 38 / 28 : 1.22,
        fontWeight: look == RetroPlayerLook.sleeve
            ? FontWeight.w500
            : current
            ? FontWeight.w800
            : FontWeight.w600,
        fontFamily: switch (look) {
          RetroPlayerLook.terminal => 'EchoMono',
          RetroPlayerLook.sleeve => 'EchoSleeveSerif',
          _ => null,
        },
        fontFamilyFallback: const ['EchoUiSC'],
      );

  @override
  double lineHorizontalInset(double fontSize, {required bool current}) =>
      switch (look) {
        RetroPlayerLook.immersive => 0,
        RetroPlayerLook.sleeve => 20,
        RetroPlayerLook.metro => 51 + (current ? 2 : 0),
        RetroPlayerLook.terminal => 18 + (current ? 2 : 0),
      };

  @override
  double get lineVerticalInset => switch (look) {
    RetroPlayerLook.metro || RetroPlayerLook.terminal => 6,
    _ => 0,
  };

  @override
  TextStyle? get lineCaptionStyle => switch (look) {
    RetroPlayerLook.metro || RetroPlayerLook.terminal => const TextStyle(
      fontFamily: 'monospace',
      fontSize: 10,
      height: 1.2,
    ),
    _ => null,
  };

  @override
  EdgeInsets get padding => EdgeInsets.symmetric(
    horizontal: look == RetroPlayerLook.terminal ? 20 : 28,
  );

  @override
  TextAlign get alternateAlign =>
      look == RetroPlayerLook.sleeve ? TextAlign.center : TextAlign.start;

  @override
  Widget buildLine(BuildContext context, LyricLineState line) => switch (look) {
    RetroPlayerLook.immersive => Align(
      alignment: Alignment.centerLeft,
      child: _words(line),
    ),
    RetroPlayerLook.sleeve => Stack(
      fit: StackFit.expand,
      children: [
        if (line.current)
          Align(
            alignment: Alignment.centerLeft,
            child: ColoredBox(
              color: line.surface.accent,
              child: SizedBox(width: 1, height: line.fontSize + 5),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Center(child: _words(line, align: TextAlign.center)),
        ),
      ],
    ),
    RetroPlayerLook.metro => Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 24,
          child: CustomPaint(
            painter: _StationRail(
              offset: line.offset,
              first: line.index == 0,
              rail: line.surface.dim.withValues(alpha: .33),
              active: line.surface.accent,
              fill: line.surface.chrome?.bg ?? const Color(0xFFF9F7F1),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 33),
          child: _timestamped(line, metro: true),
        ),
      ],
    ),
    RetroPlayerLook.terminal => _timestamped(line, metro: false),
  };

  Widget _timestamped(LyricLineState line, {required bool metro}) {
    final index = (line.index + 1).toString().padLeft(2, '0');
    final time = line.start == null ? '' : formatDuration(line.start!);
    final caption = metro ? '$index    $time'.trimRight() : '[$time]';
    final accent = line.surface.accent;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: line.current
            ? BoxDecoration(
                color: metro
                    ? const Color(0xFFFFFFFF)
                    : accent.withValues(alpha: .10),
                border: Border(left: BorderSide(color: accent, width: 2)),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (line.start != null || metro)
              Text(
                caption,
                maxLines: 1,
                style: lineCaptionStyle!.copyWith(
                  color: line.current ? accent : line.surface.dim,
                ),
              ),
            _words(line),
          ],
        ),
      ),
    );
  }

  Widget _words(LyricLineState line, {TextAlign align = TextAlign.start}) =>
      DefaultTextStyle(
        textAlign: align,
        style: lineTextStyle(line.fontSize, current: line.current).copyWith(
          color: line.current
              ? line.surface.ink
              : line.surface.dim.withValues(
                  alpha: line.offset.abs() < 3 ? .86 : .61,
                ),
        ),
        child: LyricText(line),
      );
}

class _StationRail extends CustomPainter {
  const _StationRail({
    required this.offset,
    required this.first,
    required this.rail,
    required this.active,
    required this.fill,
  });

  final int offset;
  final bool first;
  final Color rail, active, fill;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()..strokeWidth = 1.6;
    if (!first) {
      canvas.drawLine(
        Offset(center.dx, 0),
        center,
        paint..color = offset <= 0 ? active : rail,
      );
    }
    canvas.drawLine(
      center,
      Offset(center.dx, size.height),
      paint..color = offset < 0 ? active : rail,
    );
    canvas.drawCircle(
      center,
      offset == 0 ? 6 : 4,
      paint..color = offset <= 0 ? active : rail,
    );
    canvas.drawCircle(center, offset == 0 ? 2.5 : 2.7, paint..color = fill);
  }

  @override
  bool shouldRepaint(_StationRail oldDelegate) =>
      offset != oldDelegate.offset ||
      first != oldDelegate.first ||
      rail != oldDelegate.rail ||
      active != oldDelegate.active ||
      fill != oldDelegate.fill;
}
