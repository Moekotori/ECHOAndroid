import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 本机曲库的汇总数字，供设置里的曲库总览使用。只统计可见的本机曲目。
@immutable
final class LocalLibrarySummary {
  const LocalLibrarySummary({
    required this.tracks,
    required this.albums,
    required this.artists,
    required this.duration,
    required this.bytes,
    required this.hiRes,
    required this.lossless,
    required this.lossy,
    required this.dsd,
    this.lastMediaScan,
  });

  factory LocalLibrarySummary.fromMap(Map<Object?, Object?> v) =>
      LocalLibrarySummary(
        tracks: v['tracks'] as int? ?? 0,
        albums: v['albums'] as int? ?? 0,
        artists: v['artists'] as int? ?? 0,
        duration: Duration(milliseconds: v['durationMs'] as int? ?? 0),
        bytes: v['bytes'] as int? ?? 0,
        hiRes: v['hiRes'] as int? ?? 0,
        lossless: v['lossless'] as int? ?? 0,
        lossy: v['lossy'] as int? ?? 0,
        dsd: v['dsd'] as int? ?? 0,
        lastMediaScan: switch (v['lastMediaScanMs']) {
          final int ms when ms > 0 => DateTime.fromMillisecondsSinceEpoch(ms),
          _ => null,
        },
      );

  final int tracks, albums, artists, bytes;
  final Duration duration;
  final DateTime? lastMediaScan;

  /// 按格式分的曲目数；[lossless] 不含 [hiRes]。
  final int hiRes, lossless, lossy, dsd;
}

class LocalLibraryStats {
  const LocalLibraryStats();
  static const _channel = MethodChannel('app.echo.platform/library');

  Future<LocalLibrarySummary> read() async => LocalLibrarySummary.fromMap(
    (await _channel.invokeMapMethod<Object?, Object?>('librarySummary'))!,
  );
}
