import 'dart:math' as math;
import 'dart:typed_data';

import 'package:echo_platform/echo_platform.dart';

import 'package:material_ui/material_ui.dart';

import 'grain.dart';
import 'motion.dart';

/// 封面取色允许的色相：蓝 → 紫 → 玫红 → 红。界面里不出现绿色与黄绿。
const coverHues = <double>[
  205, 218, 232, 246, 260, 274, 288, 302, 316, 330, 344, 352, //
];

/// 派生色相在 200–356 之间反射，避免偏移到橙、黄、绿。
double _inRange(double h) {
  const lo = 200.0, hi = 356.0;
  var v = h;
  if (v > hi) v = hi - (v - hi);
  if (v < lo) v = lo + (lo - v);
  return v.clamp(lo, hi);
}

/// A catalog artwork lookup with a generated fallback.
@immutable
class CoverArt {
  const CoverArt(
    this.seed, {
    this.localTrackId,
    this.remoteArtwork,
    this.loadBytes,
  });
  final int seed;
  final String? localTrackId;
  final CloudResource? remoteArtwork;
  final Future<Uint8List?> Function(int size)? loadBytes;
  double get hue => coverHues[(seed * 5) % coverHues.length];

  @override
  bool operator ==(Object other) =>
      other is CoverArt &&
      other.seed == seed &&
      other.localTrackId == localTrackId &&
      other.remoteArtwork == remoteArtwork &&
      other.loadBytes == loadBytes;
  @override
  int get hashCode => Object.hash(seed, localTrackId, remoteArtwork, loadBytes);
}

class CoverImage extends StatelessWidget {
  const CoverImage(this.art, {super.key, this.radius = 10, this.border = true});
  final CoverArt art;
  final double radius;
  final bool border;
  // 未完成的读取不占用成图缓存，快速往返时复用同一个请求。
  static final _pending = <(Object, int), Future<Uint8List?>>{};
  static final _covers = <(Object, int), Future<Uint8List?>>{};

  /// 已经读到的封面字节。新建的封面直接用它出图，不先闪一帧生成图。
  static final _ready = <(Object, int), Uint8List>{};
  static final _localChanges = ValueNotifier<int>(0);
  static String? _lastScan;

  /// A manual rescan can replace a shared Android album image with a sibling
  /// file even when the audio file, its ID and the metadata counts are unchanged.
  static void retryAfterScan(LocalScanSnapshot scan) {
    if (!scan.isFinished || (scan.id != null && _lastScan == scan.id)) return;
    _lastScan = scan.id;
    final refreshExisting =
        scan.updatedCount > 0 ||
        (!scan.automatic && scan.phase == LocalScanPhase.completed);
    final pending = _pending.length, cached = _covers.length;
    _pending.removeWhere((key, _) => key.$1 is String);
    _covers.removeWhere(
      (key, _) => key.$1 is String && (refreshExisting || !_ready.containsKey(key)),
    );
    if (refreshExisting) _ready.removeWhere((key, _) => key.$1 is String);
    if (refreshExisting || pending != _pending.length || cached != _covers.length) {
      _localChanges.value++;
    }
  }

  static void invalidateLocal(String trackId) {
    _pending.removeWhere((key, _) => key.$1 == trackId);
    _covers.removeWhere((key, _) => key.$1 == trackId);
    _ready.removeWhere((key, _) => key.$1 == trackId);
    _localChanges.value++;
  }

  static int _sizeFor(double pixels) => pixels <= 128
      ? 128
      : pixels <= 192
      ? 192
      : pixels <= 320
      ? 320
      : 768;

  /// Shares the smallest catalog artwork request with the cover widgets.
  static Future<Uint8List?> thumbnailBytes(CoverArt art) {
    final id = art.loadBytes ?? art.remoteArtwork ?? art.localTrackId;
    return id == null ? Future.value() : _bytes(id, 128);
  }

  static Future<Uint8List?> _bytes(Object id, int size) {
    final key = (id, size);
    final hit = _covers.remove(key);
    if (hit != null) return _covers[key] = hit;
    final pending = _pending[key];
    if (pending != null) return pending;
    late final Future<Uint8List?> future;
    future =
        (switch (id) {
              final String track => const LocalCollections().artwork(
                track,
                size,
              ),
              final CloudResource art => const NavidromeLibrary().artwork(
                art,
                size,
              ),
              final Future<Uint8List?> Function(int) load => load(size),
              _ => Future<Uint8List?>.value(),
            })
            .onError<Exception>((_, _) => null)
            .then((bytes) {
              // 换图后旧请求可能比新请求晚到。
              if (!identical(_pending[key], future)) return bytes;
              if (_covers.length >= 48) {
                final oldest = _covers.keys.first;
                _ready.remove(oldest);
                _covers.remove(oldest);
              }
              _covers[key] = future;
              if (bytes != null) _ready[key] = bytes;
              return bytes;
            })
            .whenComplete(() {
              if (identical(_pending[key], future)) _pending.remove(key);
            });
    return _pending[key] = future;
  }

  // 部分远程和插件音源返回原图。预载、显示共用同一个解码尺寸和缓存键。
  static ImageProvider _image(Uint8List bytes, int size) => ResizeImage(
    MemoryImage(bytes),
    width: size,
    height: size,
    policy: ResizeImagePolicy.fit,
  );

  /// 读好并解码这张封面，`pixels` 是它将占的边长（物理像素）。
  /// 换封面前等它完成，新封面一出现就是成图。
  static Future<void> preload(
    BuildContext context,
    CoverArt art,
    double pixels,
  ) async {
    final id = art.loadBytes ?? art.remoteArtwork ?? art.localTrackId;
    if (id == null) return;
    final size = _sizeFor(pixels);
    final bytes = await _bytes(id, size);
    if (bytes == null || !context.mounted) return;
    await precacheImage(_image(bytes, size), context, onError: (_, _) {});
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(
        painter: _CoverPainter(art),
        foregroundPainter: border ? _EdgePainter(radius) : null,
        child: switch (art.loadBytes ?? art.remoteArtwork ?? art.localTrackId) {
          final id? => LayoutBuilder(
            builder: (context, bounds) {
              final edge = math.min(bounds.maxWidth, bounds.maxHeight);
              final pixels = edge * MediaQuery.devicePixelRatioOf(context);
              final size = _sizeFor(pixels);
              Widget load() => FutureBuilder<Uint8List?>(
                key: ValueKey(id),
                future: _bytes(id, size),
                initialData: _ready[(id, size)],
                builder: (context, snapshot) => switch (snapshot.data) {
                  final bytes? => Image(
                    image: _image(bytes, size),
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    // 已在图片缓存里的封面同步出现；要解码的在生成色块上淡入，
                    // 滚动列表时不会一张张「跳」出来。
                    frameBuilder: (context, child, frame, sync) => sync
                        ? child
                        : AnimatedOpacity(
                            opacity: frame == null ? 0 : 1,
                            duration: Motion.of(context, Motion.medium),
                            curve: Curves.easeOut,
                            child: child,
                          ),
                    errorBuilder: (_, _, _) => const SizedBox.expand(),
                  ),
                  null => const SizedBox.expand(),
                },
              );
              // Flutter 会推迟解码，但这里的原生/远程读取比解码更早。
              Widget artwork() {
                if (!_covers.containsKey((id, size)) &&
                    !_pending.containsKey((id, size)) &&
                    Scrollable.recommendDeferredLoadingForContext(context)) {
                  return _DeferredCover(load, key: ValueKey((id, size)));
                }
                return load();
              }

              return id is String
                  ? ListenableBuilder(
                      listenable: _localChanges,
                      builder: (_, _) => artwork(),
                    )
                  : artwork();
            },
          ),
          null => const SizedBox.expand(),
        },
      ),
    ),
  );
}

/// 仅快速滑动时的缓存未命中会走这里。减速后只为还在树中的行读取当前封面。
class _DeferredCover extends StatefulWidget {
  const _DeferredCover(this.load, {super.key});
  final Widget Function() load;

  @override
  State<_DeferredCover> createState() => _DeferredCoverState();
}

class _DeferredCoverState extends State<_DeferredCover> {
  bool _waiting = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_checkSpeed);
  }

  void _checkSpeed(Duration _) {
    if (!mounted) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      // 只跟随滚动已有的帧，不给离屏或停下的列表主动申请新帧。
      WidgetsBinding.instance.addPostFrameCallback(_checkSpeed);
      return;
    }
    setState(() => _waiting = false);
  }

  @override
  Widget build(BuildContext context) =>
      _waiting ? const SizedBox.expand() : widget.load();
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter(this.radius);
  final double radius;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(.5),
      Radius.circular(math.max(0, radius - .5)),
    ),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x14FFFFFF),
  );
  @override
  bool shouldRepaint(_EdgePainter old) => old.radius != radius;
}

class _Rng {
  _Rng(int seed) : _x = (seed * 7919) % 233280;
  int _x;
  double next() => (_x = (_x * 9301 + 49297) % 233280) / 233280;
  double p() => .1 + next() * .8;
}

Color _hsl(double h, double s, double l, [double a = 1]) =>
    HSLColor.fromAHSL(a, _inRange(h), s, l).toColor();

class _CoverPainter extends CustomPainter {
  _CoverPainter(this.art) : super(repaint: Grain.image);
  final CoverArt art;

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    final h = art.hue;
    final rnd = _Rng(art.seed);
    final side = s.longestSide;

    void blob(Offset c, double radius, Color color, [double stop = 1]) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: [0, stop],
          ).createShader(Rect.fromCircle(center: c, radius: radius)),
      );
    }

    switch ((art.seed ~/ 2 + art.seed) % 4) {
      case 0: // 柔和色块晕染
        canvas.drawRect(rect, Paint()..color = _hsl(h + 15, .5, .3));
        blob(
          Offset(s.width * rnd.p(), s.height * rnd.p()),
          side * .72,
          _hsl(h, .85, .68),
        );
        blob(
          Offset(s.width * rnd.p(), s.height * rnd.p()),
          side * .7,
          _hsl(h + 45, .8, .6),
        );
        blob(
          Offset(s.width * rnd.p(), s.height * rnd.p()),
          side * .78,
          _hsl(h + 25, .75, .5),
        );
      case 1: // 地平线日落
        final horizon = s.height * .6;
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                _hsl(h, .55, .78),
                _hsl(h + 25, .75, .62),
                _hsl(h + 40, .35, .2),
                _hsl(h + 40, .4, .09),
              ],
              stops: const [0, .6, .604, 1],
            ).createShader(rect),
        );
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(0, 0, s.width, horizon));
        canvas.drawCircle(
          Offset(s.width / 2, horizon),
          s.width * .16,
          Paint()..color = _hsl(h + 20, .95, .88),
        );
        canvas.restore();
        for (var i = 1; i <= 3; i++) {
          final y = horizon + s.height * .05 * i;
          final w = s.width * (.22 - i * .05);
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(s.width / 2, y),
              width: w,
              height: math.max(1, s.height * .008),
            ),
            Paint()..color = _hsl(h + 20, .9, .8, .35 / i),
          );
        }
      case 2: // 浅底几何
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_hsl(h + 20, .35, .9), _hsl(h, .3, .8)],
            ).createShader(rect),
        );
        final ink = Paint()..color = _hsl(h, .5, .28);
        canvas.drawCircle(
          Offset(
            s.width * (.55 + rnd.next() * .2),
            s.height * (.3 + rnd.next() * .2),
          ),
          s.width * .2,
          ink,
        );
        canvas.drawRect(
          Rect.fromLTWH(
            0,
            s.height * .72,
            s.width,
            math.max(1, s.height * .012),
          ),
          ink,
        );
      default: // 暗底光斑
        canvas.drawRect(rect, Paint()..color = _hsl(h, .3, .08));
        blob(
          Offset(s.width * .5, s.height * 1.2),
          side * 1.05,
          _hsl(h, .8, .5),
          .62,
        );
        blob(
          Offset(s.width * rnd.p(), s.height * .28),
          side * .4,
          _hsl(h + 40, .9, .75, .45),
        );
    }
    Grain.paint(canvas, rect, opacity: .16);
  }

  @override
  bool shouldRepaint(_CoverPainter old) => old.art != art;
}
