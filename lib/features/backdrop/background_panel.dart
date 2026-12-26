import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/page_surface.dart';
import '../../design/pressable.dart';
import '../../design/theme.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'app_background.dart';
import 'background_crop_page.dart';
import 'background_render.dart';

/// 「设置 → 外观 → 自定义背景」顶部：浅色、深色两张手机小样并排铺在页面上，
/// 各画处理后的真实背景、该模式的实际遮罩和页面示意（含磨砂卡片）；
/// 没选图时是一张空小样。下面一行文字操作。点小样调整范围，按住小样对比
/// 没调色前的原图。移除后原地给几秒「撤销」，过了才删文件。
class BackgroundPanel extends StatefulWidget {
  const BackgroundPanel({super.key});

  @override
  State<BackgroundPanel> createState() => _BackgroundPanelState();
}

class _BackgroundPanelState extends State<BackgroundPanel> {
  static const _undoWindow = Duration(seconds: 8);

  bool _busy = false;
  bool _comparing = false;
  Timer? _undoTimer;
  AppBackground? _background;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _background = BackgroundScope.of(context);
  }

  @override
  void dispose() {
    // 离开页面就不再提供撤销，刚移除的图随之删除。
    _undoTimer?.cancel();
    unawaited(_background?.commitRemove());
    super.dispose();
  }

  Future<void> _remove() => _guard(() async {
    final background = BackgroundScope.of(context);
    await background.remove();
    _undoTimer?.cancel();
    _undoTimer = Timer(_undoWindow, () => background.commitRemove());
  });

  void _undo() {
    _undoTimer?.cancel();
    BackgroundScope.of(context).undoRemove();
  }

  void _compare(bool on) {
    if (on == _comparing) return;
    if (on) EchoHaptics.selectionClick(context);
    setState(() => _comparing = on);
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() => _guard(() async {
    final l10n = context.l10n;
    final background = BackgroundScope.of(context);
    final pick = background.pick;
    if (pick == null) {
      showEchoToast(context, l10n.backgroundUnavailable);
      return;
    }
    Uint8List? bytes;
    try {
      bytes = await pick();
    } on PlatformException catch (e) {
      if (mounted && e.code != 'requestBusy') {
        showEchoToast(context, l10n.backgroundUnreadable);
      }
      return;
    }
    if (bytes == null || !mounted) return;
    final ui.Image image;
    try {
      image = await decodeBackground(bytes);
    } on Object {
      if (mounted) showEchoToast(context, l10n.backgroundUnreadable);
      return;
    }
    if (!mounted) {
      image.dispose();
      return;
    }
    final crop = await showBackgroundCrop(context, image);
    if (crop == null) {
      image.dispose();
      return;
    }
    await background.adopt(bytes, image, crop);
  });

  Future<void> _frame() => _guard(() async {
    final background = BackgroundScope.of(context);
    final source = background.source;
    if (source == null) return;
    final crop = await showBackgroundCrop(
      context,
      source,
      initial: background.crop,
    );
    if (crop != null && mounted) {
      SettingsScope.read(context).setAll(AppBackground.cropValues(crop));
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final background = BackgroundScope.of(context);
    final has = background.hasImage;
    final screen = MediaQuery.sizeOf(context);
    final aspect = screen.isEmpty ? 9 / 19.5 : screen.width / screen.height;
    final width = has
        ? math.min(150.0, (screen.width - 40 - 20) / 2)
        : math.min(176.0, screen.width * .44);
    final source = background.source;
    final original = _comparing && source != null
        ? (
            image: source,
            crop: normalizeCrop(
              background.crop,
              Size(source.width.toDouble(), source.height.toDouble()),
              aspect,
            ),
          )
        : null;
    Widget phone(Widget child) => SizedBox(
      width: width,
      child: AspectRatio(aspectRatio: aspect, child: child),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
      child: Column(
        children: [
          GestureDetector(
            onLongPressStart: has ? (_) => _compare(true) : null,
            onLongPressEnd: has ? (_) => _compare(false) : null,
            onLongPressCancel: () => _compare(false),
            child: Pressable(
              scale: .97,
              onTap: has ? _frame : _choose,
              semanticLabel: has ? l10n.backgroundFrame : l10n.backgroundChoose,
              child: AnimatedOpacity(
                opacity: _busy ? .6 : 1,
                duration: Motion.of(context, Motion.fast),
                child: has
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final (i, (palette, label)) in [
                            (
                              EchoPalettes.lightOf(context),
                              l10n.backgroundPreviewLight,
                            ),
                            (
                              EchoPalettes.darkOf(context),
                              l10n.backgroundPreviewDark,
                            ),
                          ].indexed) ...[
                            if (i > 0) const SizedBox(width: 20),
                            Column(
                              children: [
                                phone(
                                  _Preview(
                                    data: background.preview,
                                    palette: palette,
                                    original: original,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  original == null
                                      ? label
                                      : '$label · ${l10n.backgroundLookOriginal}',
                                  style: TextStyle(fontSize: 12, color: c.fg2),
                                ),
                              ],
                            ),
                          ],
                        ],
                      )
                    : phone(_EmptyPreview(label: l10n.backgroundChoose)),
              ),
            ),
          ),
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            child: has
                ? Row(
                    key: const ValueKey('actions'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _TextAction(
                        label: l10n.backgroundReplace,
                        icon: Icons.photo_library_outlined,
                        color: c.fg,
                        onTap: _choose,
                      ),
                      _TextAction(
                        label: l10n.backgroundFrame,
                        icon: Icons.crop_rounded,
                        color: c.fg,
                        onTap: _frame,
                      ),
                      _TextAction(
                        label: l10n.remove,
                        icon: Icons.delete_outline_rounded,
                        color: c.fg2,
                        onTap: _remove,
                      ),
                    ],
                  )
                : background.canUndoRemove
                ? Row(
                    key: const ValueKey('undo'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          l10n.backgroundRemoved,
                          style: TextStyle(fontSize: 14, color: c.fg2),
                        ),
                      ),
                      _Dot(color: c.fg3),
                      _TextAction(
                        label: l10n.backgroundUndo,
                        color: c.fg,
                        onTap: _undo,
                      ),
                    ],
                  )
                : Padding(
                    key: const ValueKey('hint'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 6,
                    ),
                    child: Text(
                      l10n.backgroundEmpty,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 19 / 13,
                        color: c.fg2,
                      ),
                    ),
                  ),
          ),
          if (has)
            Text(
              l10n.backgroundPanelHint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 17 / 12, color: c.fg2),
            ),
        ],
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.color,
    required this.onTap,
    this.icon,
  });
  final String label;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .94,
    onTap: onTap,
    semanticLabel: label,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final icon?) ...[
            Icon(icon, size: 16, color: color.withValues(alpha: .75)),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 3,
    height: 3,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

const _radius = 20.0;

class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.palette, this.glow});
  final Widget child;
  final EchoColors? palette;

  /// 投影染上壁纸的点缀色，小样像是被自己的画面照亮；没有点缀色时用普通投影。
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final edge = (palette ?? c).hair;
    return DecoratedBox(
      // 小样和页面用同一张图，靠一层投影从底上浮起来。
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_radius),
        boxShadow: [
          BoxShadow(
            color: c.dockShadow,
            blurRadius: 24,
            spreadRadius: -12,
            offset: const Offset(0, 14),
          ),
          if (glow case final glow?)
            BoxShadow(
              color: glow.withValues(alpha: c.isDark ? .45 : .38),
              blurRadius: 36,
              spreadRadius: -8,
              offset: const Offset(0, 18),
            ),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          border: Border.all(color: edge),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: child,
        ),
      ),
    );
  }
}

/// 处理后的背景、实际遮罩，再画一页示意内容和底栏，看得出文字压在图上的效果。
class _Preview extends StatelessWidget {
  const _Preview({required this.data, required this.palette, this.original});
  final PageBackdropData? data;

  /// 按住对比时的原图（只取景、不调色），遮罩照旧，只看调色前后的差别。
  final ({ui.Image image, Rect crop})? original;

  /// 小样画的是哪一侧（浅色或深色），和此刻的明暗无关。
  final EchoColors palette;

  @override
  Widget build(BuildContext context) {
    final c = palette;
    final data = this.data;
    return _Frame(
      palette: c,
      glow: data == null || data.accents.isEmpty ? null : data.accents.last,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: c.bg),
          if (data != null) ...[
            // 按住对比时原图和调色后的画面交叉淡入淡出。
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              child: original != null
                  ? CustomPaint(
                      key: const ValueKey('original'),
                      size: Size.infinite,
                      painter: _OriginalPainter(original!),
                    )
                  : SizedBox.expand(
                      key: const ValueKey('tuned'),
                      child: RawImage(
                        image: data.image,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
            ),
            ColoredBox(color: c.bg.withValues(alpha: data.veilFor(c))),
          ],
          CustomPaint(painter: _PageSketch(c)),
        ],
      ),
    );
  }
}

class _OriginalPainter extends CustomPainter {
  const _OriginalPainter(this.original);
  final ({ui.Image image, Rect crop}) original;

  @override
  void paint(Canvas canvas, Size size) {
    final image = original.image, crop = original.crop;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(
        crop.left * image.width,
        crop.top * image.height,
        crop.width * image.width,
        crop.height * image.height,
      ),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_OriginalPainter old) => old.original != original;
}

class _EmptyPreview extends StatelessWidget {
  const _EmptyPreview({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return _Frame(
      child: ColoredBox(
        color: c.surface,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, size: 28, color: c.fg2),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 13, color: c.fg2)),
          ],
        ),
      ),
    );
  }
}

/// 页面示意：大标题、几行条目和底部悬浮栏，按小样宽度等比画。
class _PageSketch extends CustomPainter {
  _PageSketch(this.c);
  final EchoColors c;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 100;
    RRect bar(double x, double y, double w, double h) => RRect.fromLTRBR(
      x * u,
      y * u,
      (x + w) * u,
      (y + h) * u,
      Radius.circular(h * u / 2),
    );
    final strong = Paint()..color = c.fg.withValues(alpha: .85);
    final soft = Paint()..color = c.fg.withValues(alpha: .35);
    final faint = Paint()..color = c.fg.withValues(alpha: .18);

    // 状态栏：左边时间、中间挖孔、右边信号和电池，让小样一眼看得出是手机。
    canvas.drawRRect(bar(9, 5.5, 9, 2.6), soft);
    canvas.drawCircle(
      Offset(size.width / 2, 6.8 * u),
      2.2 * u,
      Paint()..color = const Color(0xE6000000),
    );
    canvas.drawRRect(bar(74, 5.5, 4.5, 2.6), soft);
    canvas.drawRRect(
      RRect.fromLTRBR(80 * u, 5.3 * u, 91 * u, 8.3 * u, Radius.circular(u)),
      soft,
    );

    canvas.drawRRect(bar(9, 22, 40, 6), strong);
    canvas.drawRRect(bar(9, 32, 26, 3), soft);
    // 条目放在一张磨砂卡片里，和页面上的 GlassCard 一样半透明、带细亮边。
    final card = RRect.fromLTRBR(
      5 * u,
      42 * u,
      size.width - 5 * u,
      (42 + 4 * 17 + 3) * u,
      Radius.circular(6 * u),
    );
    canvas.drawRRect(
      card,
      Paint()..color = c.surface.withValues(alpha: c.isDark ? .5 : .56),
    );
    canvas.drawRRect(
      card,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: c.isDark ? .08 : .5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .6,
    );
    for (var i = 0; i < 4; i++) {
      final y = 46.0 + i * 17;
      canvas.drawRRect(
        RRect.fromLTRBR(
          9 * u,
          y * u,
          21 * u,
          (y + 12) * u,
          Radius.circular(3 * u),
        ),
        faint,
      );
      canvas.drawRRect(bar(26, y + 2, 44 - i * 5, 3.2), strong);
      canvas.drawRRect(bar(26, y + 7.5, 24, 2.6), soft);
    }
    final dock = RRect.fromLTRBR(
      7 * u,
      size.height - 20 * u,
      size.width - 7 * u,
      size.height - 8 * u,
      Radius.circular(6 * u),
    );
    canvas.drawRRect(dock, Paint()..color = c.glass);
    canvas.drawRRect(
      dock,
      Paint()
        ..color = c.glassLine
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_PageSketch old) => old.c != c;
}
