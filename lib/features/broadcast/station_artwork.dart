import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/eq_bars.dart';
import '../../design/motion.dart';
import '../library/track.dart';
import 'broadcast_cover.dart';
import 'recommended_stations.dart';

/// 内置电台打包封面的字节，给锁屏和通知用；不是内置电台时为空。
Future<Uint8List?> bundledStationArtBytes(BroadcastStation station) async {
  final asset = bundledStationArt(station.url);
  if (asset == null) return null;
  final data = await rootBundle.load(asset);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// 播放器显示用的电台曲目：标题是台名，副标题是类型，封面是电台图。
Track stationTrack(BroadcastStation station) {
  final asset = bundledStationArt(station.url);
  final url = station.artwork;
  return Track(
    id: station.mediaId,
    title: station.name,
    artist: stationGenre(station),
    album: '',
    duration: Duration.zero,
    quality: AudioQuality.lossy(station.codec ?? '', ''),
    cover: switch ((asset, url)) {
      (final asset?, _) => broadcastCover(asset, () => rootBundle.load(asset)),
      (null, final url?) => broadcastCover(url, () => readNetworkImage(url)),
      _ => CoverArt(station.url.hashCode),
    },
    indexKey: '#',
  );
}

/// 一个电台相对当前播放的状态，决定封面上的标记。
enum StationPlayback { idle, playing, paused, buffering, failed }

/// 电台封面：内置电台用打包的封面，其它用目录给的网络图标，都没有时画频率或首字。
/// 正在收听时盖一层暗色并显示跳动竖条或缓冲圈。
class StationArtwork extends StatelessWidget {
  const StationArtwork({
    super.key,
    required this.station,
    required this.width,
    required this.height,
    this.radius = 10,
    this.playback = StationPlayback.idle,
  });

  final BroadcastStation station;
  final double width, height, radius;
  final StationPlayback playback;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (width * dpr).ceil();
    final fallback = _Monogram(name: station.name, height: height);
    final Widget image = switch ((
      bundledStationArt(station.url),
      station.artwork,
    )) {
      (final asset?, _) => Image.asset(
        asset,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        fit: BoxFit.cover,
      ),
      (null, final url?) => Image.network(
        url,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        fit: BoxFit.cover,
        frameBuilder: (_, child, frame, sync) => sync
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 220),
                child: child,
              ),
        errorBuilder: (_, _, _) => fallback,
      ),
      _ => fallback,
    };
    final active = playback != StationPlayback.idle;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: EchoColors.of(context).surfaceHigh),
            image,
            AnimatedOpacity(
              opacity: active ? 1 : 0,
              duration: Motion.of(context, Motion.fast),
              child: ColoredBox(
                color: const Color(0x73000000),
                child: Center(child: _mark()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mark() => switch (playback) {
    StationPlayback.buffering => const SizedBox.square(
      dimension: 16,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: Color(0xFFFFFFFF),
      ),
    ),
    StationPlayback.failed => const Icon(
      Icons.priority_high_rounded,
      size: 18,
      color: Color(0xFFFFFFFF),
    ),
    StationPlayback.idle => const SizedBox.shrink(),
    _ => EqBars(
      playing: playback == StationPlayback.playing,
      size: const Size(14, 16),
    ),
  };
}

/// 没有图时的封面：名字里有调频频率就排频率，否则排名字首字。
class _Monogram extends StatelessWidget {
  const _Monogram({required this.name, required this.height});

  final String name;
  final double height;

  static final _frequency = RegExp(
    r'(FM|AM)\s?(\d{2,4}(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final match = _frequency.firstMatch(name);
    final text = name.trim();
    return ColoredBox(
      color: c.surfaceHigh,
      child: Center(
        child: match != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    match.group(1)!.toUpperCase(),
                    style: TextStyle(
                      fontSize: height * .17,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1,
                      color: c.fg3,
                    ),
                  ),
                  Text(
                    match.group(2)!,
                    style: TextStyle(
                      fontSize: height * .3,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.4,
                      color: c.fg2,
                    ),
                  ),
                ],
              )
            : Text(
                text.isEmpty ? '·' : text.characters.first.toUpperCase(),
                style: TextStyle(
                  fontSize: height * .42,
                  fontWeight: FontWeight.w600,
                  color: c.fg2,
                ),
              ),
      ),
    );
  }
}
