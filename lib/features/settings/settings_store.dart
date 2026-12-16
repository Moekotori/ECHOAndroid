import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 设置的读写。值只有 bool、String、double 三种，以 JSON 存放。
abstract interface class SettingsStore {
  Future<Map<String, Object>> load();
  Future<void> save(Map<String, Object> values);
}

/// 测试、网页预览用：不落盘。
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([Map<String, Object>? values]) : _values = {...?values};
  Map<String, Object> _values;

  @override
  Future<Map<String, Object>> load() async => {..._values};

  @override
  Future<void> save(Map<String, Object> values) async => _values = {...values};
}

/// 应用私有目录下的 `settings.json`。先写临时文件再改名，写到一半被杀掉也不会留下坏文件。
class FileSettingsStore implements SettingsStore {
  FileSettingsStore(this.file);

  final File file;
  static const _version = 1;

  static Future<SettingsStore> open({String fileName = 'settings.json'}) async {
    if (kIsWeb) return MemorySettingsStore();
    try {
      final dir = await getApplicationSupportDirectory();
      return FileSettingsStore(
        File('${dir.path}${Platform.pathSeparator}$fileName'),
      );
    } on Object catch (e) {
      debugPrint('设置存储不可用，本次只保存在内存：$e');
      return MemorySettingsStore();
    }
  }

  @override
  Future<Map<String, Object>> load() async {
    try {
      if (!await file.exists()) return {};
      final json = jsonDecode(await file.readAsString());
      if (json case {
        'version': _version,
        'values': final Map<String, Object?> values,
      }) {
        return {
          for (final MapEntry(:key, :value) in values.entries)
            if (value case final Object v
                when v is bool || v is String || v is num)
              key: v is num ? v.toDouble() : v,
        };
      }
    } on Object catch (e) {
      debugPrint('设置文件无法读取，使用默认值：$e');
    }
    return {};
  }

  @override
  Future<void> save(Map<String, Object> values) async {
    final tmp = File('${file.path}.tmp');
    await file.parent.create(recursive: true);
    await tmp.writeAsString(
      jsonEncode({'version': _version, 'values': values}),
      flush: true,
    );
    await tmp.rename(file.path);
  }
}
