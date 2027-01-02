import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const echoMobileSourceUrl = 'https://github.com/Moekotori/ECHOAndroid';

/// 随应用打包、需要单独列出声明的组件：原生音频库、数据和歌词引擎。
///
/// 声明原文取自各自的来源目录（音频部分在 ECHOAndroid 子模块里），经 Flutter 资源打包，
/// 再登记进 [LicenseRegistry]，与 Dart 依赖的许可在同一处读取。
@immutable
class BundledNotice {
  const BundledNotice(
    this.name,
    this.license,
    this.files, {
    this.source,
    this.androidOnly = true,
  });
  final String name;

  /// 许可证的 SPDX 标识，显示在名称旁。
  final String license;
  final List<String> files;

  /// 上游源码地址，LGPL 等许可要求能找到对应源码。
  final String? source;

  /// 只随 Android 的原生播放器打包。
  final bool androidOnly;
}

const _audio = 'third_party/echoandroid/core/playback/third_party/licenses';
const _autoEq = 'third_party/echoandroid/core/data/src/main/assets/autoeq';

const bundledNotices = [
  BundledNotice(
    'ECHO Mobile',
    'GPL-3.0-only',
    ['LICENSE'],
    androidOnly: false,
    source: echoMobileSourceUrl,
  ),
  BundledNotice(
    'ECHOAndroid',
    'AGPL-3.0-only',
    ['third_party/echoandroid/LICENSE'],
    androidOnly: false,
    source:
        '$echoMobileSourceUrl/tree/2f3cdfcfa4cf021084112c8f1ce6195405cab340',
  ),
  BundledNotice('NeriPlayer / NeriPlayer-Core · cwuom', 'GPL-3.0', [
    'third_party/neri/licenses/core-LICENSE',
  ], source: 'https://github.com/cwuom/NeriPlayer'),
  BundledNotice(
    'NeriPlayer NLA v3 · cwuom',
    'CC BY-NC-SA 4.0 / dictionaries',
    ['third_party/neri/licenses/NOTICE'],
    source:
        'https://github.com/cwuom/NeriPlayer/releases/tag/lyric-alignment-v3',
  ),
  BundledNotice('ExecuTorch', 'BSD-3-Clause', [
    'third_party/neri/licenses/ET-LICENSE',
  ], source: 'https://github.com/pytorch/executorch/tree/v1.5.1'),
  BundledNotice('FFmpeg', 'LGPL-2.1-or-later', [
    '$_audio/FFmpeg-NOTICE.txt',
    '$_audio/FFmpeg-LGPL-2.1.txt',
  ], source: 'https://ffmpeg.org/releases/ffmpeg-6.1.6.tar.xz'),
  BundledNotice('WavPack', 'BSD-3-Clause', [
    'third_party/wavpack/LICENSE.txt',
  ], source: 'https://www.wavpack.com/wavpack-5.8.1.tar.xz'),
  BundledNotice(
    'AndroidX Media3 FFmpeg',
    'Apache-2.0',
    ['$_audio/FFmpeg-NOTICE.txt', '$_audio/Media3-FFmpeg-Apache-2.0.txt'],
    source:
        'https://github.com/androidx/media/tree/1.10.1/libraries/decoder_ffmpeg',
  ),
  BundledNotice('Signalsmith Audio / STFX', 'MIT / BSL-1.0', [
    '$_audio/sound-effects/NOTICE.txt',
    '$_audio/sound-effects/signalsmith-basics-LICENSE.txt',
    '$_audio/sound-effects/signalsmith-dsp-LICENSE.txt',
    '$_audio/sound-effects/signalsmith-stfx-LICENSE.txt',
  ]),
  BundledNotice('Airwindows', 'MIT', [
    '$_audio/sound-effects/airwindows-tape-LICENSE.txt',
    '$_audio/sound-effects/airwindows-colors-LICENSE.txt',
    '$_audio/sound-effects/airwindows-modulation-LICENSE.txt',
    '$_audio/sound-effects/airwindows-character-LICENSE.txt',
  ]),
  BundledNotice(
    'SADIE II HRTF',
    'Apache-2.0',
    ['$_audio/sadie-hrtf-NOTICE.txt', '$_audio/sadie-hrtf-LICENSE.txt'],
    source:
        'https://github.com/kcat/openal-soft/blob/b7463649fd73188146e3b1467a91e7f0926a6d04/hrtf/Default%20HRTF.mhr',
  ),
  BundledNotice('AutoMix', 'Apache-2.0', [
    '$_audio/automix-NOTICE.txt',
    '$_audio/automix-Apache-2.0.txt',
  ]),
  BundledNotice(
    'AutoEq',
    'MIT',
    ['$_autoEq/NOTICE.txt', '$_autoEq/LICENSE.txt'],
    androidOnly: false,
    source:
        'https://github.com/jaakkopasanen/AutoEq/tree/7ae0f56d53074872b028649617a22bbb4232feb7',
  ),
  BundledNotice(
    'JIZURA',
    'MIT',
    ['third_party/jizura/LICENSE'],
    androidOnly: false,
    source:
        'https://github.com/852wa/JIZURA/tree/4c8278cef161b38b132055e7b5efa112a5d41790',
  ),
  BundledNotice('qrc-decoder', 'MIT', [
    'third_party/qrc-decoder/LICENSE',
  ], source: 'https://github.com/apoint123/qrc-decoder'),
];

/// 一个组件和它的全部许可文本。
@immutable
class LicensedComponent {
  const LicensedComponent({
    required this.name,
    required this.entries,
    this.license,
    this.source,
  });
  final String name;
  final String? license, source;
  final List<LicenseEntry> entries;
}

typedef LicenseCatalog = ({
  List<LicensedComponent> bundled,
  List<LicensedComponent> packages,
});

bool _registered = false;

/// 把随附组件的声明登记进 [LicenseRegistry]；只登记一次。读不到的文件跳过。
void _registerBundledNotices({required bool android}) {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final notice in bundledNotices) {
      if (notice.androidOnly && !android) continue;
      for (final file in notice.files) {
        try {
          yield LicenseEntryWithLineBreaks([
            notice.name,
          ], await rootBundle.loadString(file, cache: false));
        } on FlutterError {
          continue;
        }
      }
    }
  });
}

/// 读出全部许可并按组件归并：随附组件按声明的顺序，其余依赖按名称排序。
///
/// [android] 为真时包含只随 Android 原生播放器打包的音频组件。
Future<LicenseCatalog> loadLicenseCatalog({required bool android}) async {
  _registerBundledNotices(android: android);
  final byName = <String, List<LicenseEntry>>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final name in entry.packages) {
      (byName[name] ??= []).add(entry);
    }
  }
  final bundled = [
    for (final notice in bundledNotices)
      if (byName.remove(notice.name) case final entries?)
        LicensedComponent(
          name: notice.name,
          license: notice.license,
          source: notice.source,
          entries: entries,
        ),
  ];
  final names = byName.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return (
    bundled: bundled,
    packages: [
      for (final name in names)
        LicensedComponent(name: name, entries: byName[name]!),
    ],
  );
}
