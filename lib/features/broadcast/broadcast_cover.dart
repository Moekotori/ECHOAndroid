import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../../design/cover_art.dart';

final _covers = <String, CoverArt>{};

/// 播放器、迷你条显示电台和单集时用的封面。[read] 读原图字节，按显示尺寸缩小后再交给 [CoverImage]，
/// 几千像素的播客封面不会整张解码。同一 [key] 复用同一个对象，播放器换状态时封面不重载。
CoverArt broadcastCover(String key, Future<ByteData?> Function() read) {
  if (_covers[key] case final cover?) return cover;
  if (_covers.length >= 32) _covers.remove(_covers.keys.first);
  return _covers[key] = CoverArt(
    key.hashCode,
    loadBytes: (size) async {
      try {
        final data = await read();
        return data == null ? null : await _shrink(data, size);
      } on Exception {
        return null;
      }
    },
  );
}

/// 读一张网络图的原始字节，失败返回空。
Future<ByteData?> readNetworkImage(String url) async {
  try {
    return await NetworkAssetBundle(Uri.parse(url)).load('');
  } on Exception {
    return null;
  }
}

/// 长边超过 [edge] 时缩到 [edge] 并重新编码为 PNG，否则原样返回。
Future<Uint8List> _shrink(ByteData data, int edge) async {
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  var shrunk = false;
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final long = w > h ? w : h;
      if (long <= edge) return ui.TargetImageSize(width: w, height: h);
      shrunk = true;
      return ui.TargetImageSize(
        width: (w * edge / long).round(),
        height: (h * edge / long).round(),
      );
    },
  );
  try {
    if (!shrunk) return bytes;
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    return png == null
        ? bytes
        : png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    codec.dispose();
  }
}
