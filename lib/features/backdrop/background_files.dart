import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 背景图原件的存放处。设置里只记文件名，图片本身放在应用私有目录。
abstract interface class BackgroundFiles {
  Future<Uint8List?> read(String name);

  /// 写入一张新图，返回它的文件名。
  Future<String> write(Uint8List bytes);
  Future<void> delete(String name);
}

/// 测试、网页预览用：只在内存里。
class MemoryBackgroundFiles implements BackgroundFiles {
  final _files = <String, Uint8List>{};
  var _next = 0;

  @override
  Future<Uint8List?> read(String name) async => _files[name];

  @override
  Future<String> write(Uint8List bytes) async {
    final name = 'bg-${_next++}.jpg';
    _files[name] = bytes;
    return name;
  }

  @override
  Future<void> delete(String name) async => _files.remove(name);
}

/// 应用私有目录下的 `backgrounds/`。每次换图写一个新文件，旧文件在设置改完后删除。
class DirectoryBackgroundFiles implements BackgroundFiles {
  DirectoryBackgroundFiles._(this._dir);
  final Directory _dir;

  static Future<BackgroundFiles> open() async {
    if (kIsWeb) return MemoryBackgroundFiles();
    try {
      final base = await getApplicationSupportDirectory();
      return DirectoryBackgroundFiles._(
        Directory('${base.path}${Platform.pathSeparator}backgrounds'),
      );
    } on Object catch (e) {
      debugPrint('背景图目录不可用，本次只保存在内存：$e');
      return MemoryBackgroundFiles();
    }
  }

  /// 只接受自己写出的文件名，设置被改坏时也不会读到目录以外。
  File? _file(String name) => RegExp(r'^bg-\d+\.jpg$').hasMatch(name)
      ? File('${_dir.path}${Platform.pathSeparator}$name')
      : null;

  @override
  Future<Uint8List?> read(String name) async {
    final file = _file(name);
    if (file == null || !await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<String> write(Uint8List bytes) async {
    await _dir.create(recursive: true);
    final name = 'bg-${DateTime.now().microsecondsSinceEpoch}.jpg';
    final file = _file(name)!;
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
    return name;
  }

  @override
  Future<void> delete(String name) async {
    try {
      await _file(name)?.delete();
    } on FileSystemException {
      // Already gone.
    }
  }
}
