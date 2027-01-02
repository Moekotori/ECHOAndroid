import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../lyrics/jizura/jizura_options.dart';
import 'settings_store.dart';

/// 用记录类型比较应用级外观与语言设置。
/// 明暗由 [ThemeClock] 另算，因为定时切换还取决于时间。
typedef AppLook = ({double textScale, String motion, String language});

const keyboardShortcutsKey = 'keyboardShortcuts';

/// 设置项的当前值。改动后 300 毫秒合并写一次到 [SettingsStore]。
///
/// 读取存档时只接受已知的键，且类型要和默认值一致；旧版本留下的未知键或
/// 类型不对的值会被忽略，对应项回到默认值。
class SettingsController extends ChangeNotifier {
  SettingsController({Map<String, Object>? initial, SettingsStore? store})
    : _store = store {
    if (initial != null) _merge(initial);
  }

  /// 读出存档后再创建，避免启动后先闪一下默认外观。
  static Future<SettingsController> load(
    SettingsStore store, {
    Future<Map<String, Object>> Function()? readLegacyMseb,
    Future<Map<String, Object>> Function()? readLegacyAudio,
    Future<bool> Function()? readLegacyFolderWatch,
  }) async {
    final saved = await store.load();
    final settings = SettingsController(initial: saved, store: store);
    // 全新安装没有存档，先走一遍引导；升级上来的人已有存档，不再打扰。
    if (saved.isEmpty) settings._values['onboarded'] = false;
    final migrated = <String, Object>{};
    // 三组设置独立读取，失败只影响该组，合并时始终优先保留已保存的值。
    Future<T?> read<T>(Future<T> Function()? load, Set<String> missing) async {
      if (load == null || missing.isEmpty) return null;
      try {
        return await load();
      } on Exception {
        settings._pendingLegacy.addAll(missing);
        return null;
      }
    }

    final watchMissing = <String>{
      if (saved['watchFolders'] is! bool) 'watchFolders',
    };
    final missing = _msebDefaults.keys.toSet()..removeAll(saved.keys);
    final audioMissing = <String>{
      ..._androidAudioDefaults.keys,
      'eqPortablePresets',
    }..removeAll(saved.keys);
    final (watch, mseb, audio) = await (
      read(readLegacyFolderWatch, watchMissing),
      read(readLegacyMseb, missing),
      read(readLegacyAudio, audioMissing),
    ).wait;
    if (watch != null) {
      migrated['watchFolders'] = watch;
    } else if (settings._pendingLegacy.contains('watchFolders')) {
      settings._values['watchFolders'] = false;
    }
    if (saved['libraryTabsHidden'] case final String hidden
        when hidden.isNotEmpty && !saved.containsKey('libraryTabsOff')) {
      migrated['libraryTabsOff'] = hidden;
    }
    if (audio != null) {
      for (final key in audioMissing) {
        if (audio[key] case final Object value) migrated[key] = value;
      }
    }
    // 明确读到空的 MSEB 时可在本次迁移写入中补齐默认值。仅探测空存档时不单独写盘。
    if (mseb != null &&
        (migrated.isNotEmpty || missing.any(mseb.containsKey))) {
      for (final key in missing) {
        migrated[key] = mseb[key] ?? settings._values[key]!;
      }
    }
    if (migrated.isNotEmpty) {
      if (saved.isEmpty) migrated['onboarded'] = false;
      settings._merge(migrated);
      // 通过类型检查和归一化后再写盘，旧存储中的无效值不带入新文件。
      migrated.updateAll((key, _) => settings._values[key]!);
      try {
        await store.save({...saved, ...migrated});
      } on Exception {
        settings._dirty = true;
      }
    }
    return settings;
  }

  final SettingsStore? _store;
  String? _importedLyricsFont;
  String? get importedLyricsFont => _importedLyricsFont;

  void setImportedLyricsFont(String? family) {
    if (_importedLyricsFont == family) return;
    _importedLyricsFont = family;
    notifyListeners();
  }

  static final _msebDefaults = <String, Object>{
    'msebOn': false,
    'msebUserPresets': '[]',
    for (final band in PlaybackMsebBand.values) 'mseb.${band.name}': 0.0,
  };
  static const _androidAudioDefaults = <String, Object>{
    'audioInterruptionPolicy': 'duck',
    'mixWithOtherApps': false,
    'pauseOnMute': false,
    'stopOnTaskRemoved': false,
    'usbSampleRate': '0',
    'usbBitDepth': '0',
    'usbChannels': '0',
    'usbKeepAlive': true,
    'usbKeepAliveByDevice': '{}',
    'usbDopLimits': '{}',
    'usbVolumeMode': 'software',
    'usbBufferMode': 'stable',
  };
  final _pendingLegacy = <String>{};
  bool awaitsLegacyValue(String key) => _pendingLegacy.contains(key);
  Timer? _pending;
  bool _dirty = false;
  Future<void> _writes = Future<void>.value();
  bool _disposed = false;

  static bool _hasLegacyCalibration(Map<String, Object?> saved) {
    for (final side in ['left', 'right']) {
      if (saved['channel.$side.invert'] == true) return true;
      for (final field in ['gain', 'delay', 'low', 'mid', 'high']) {
        final value = saved['channel.$side.$field'];
        if (value is num && value.isFinite && value != 0) return true;
      }
    }
    return false;
  }

  void _merge(Map<String, Object> saved) {
    if (saved['miniTranslation'] is! bool &&
        saved['outsideTranslation'] is bool) {
      _values['miniTranslation'] = saved['outsideTranslation']!;
    }
    for (final MapEntry(:key, :value) in saved.entries) {
      final current = _values[key];
      if (current == null) continue;
      final ok = switch (current) {
        bool() => value is bool,
        String() => value is String,
        num() => value is num && value.isFinite,
        _ => false,
      };
      if (ok) {
        _values[key] = switch (value) {
          final String language when key == 'language' => normalizeAppLanguage(
            language,
          ),
          num() => value.toDouble(),
          _ => value,
        };
      }
    }
    if (saved['channelSidesOn'] is! bool && _hasLegacyCalibration(saved)) {
      _values['channelSidesOn'] = true;
    }
    // The old slider stored zero for off and otherwise stored the fade length.
    final legacyFade = saved['crossfade'];
    if (legacyFade is num && legacyFade.isFinite && legacyFade > 0) {
      if (saved['trackFade'] is! bool) _values['trackFade'] = true;
      if (saved['trackFadeSeconds'] is! num) {
        _values['trackFadeSeconds'] = legacyFade.toDouble();
      }
    }
    final fadeSeconds = number('trackFadeSeconds');
    _values['trackFadeSeconds'] = fadeSeconds.isFinite
        ? fadeSeconds.clamp(.5, 5).toDouble()
        : 1.5;
    // Older stores wrote DoP even when the listener had never chosen a DSD mode.
    if (saved['dsdMode'] == LocalDsdMode.dop.name &&
        saved['dsdModeVersion'] != 2) {
      _values['dsdMode'] = LocalDsdMode.auto.name;
    }
    _values['dsdMode'] = dsdMode.name;
    _values['pcmUpsampling'] = pcmUpsampling.name;
    _values['pcmVoicing'] = pcmVoicing.name;
    _values['pcmReconstruction'] = pcmReconstruction.name;
    _values['shuffleMode'] = shuffleRule.name;
    _values['shuffleRecentCount'] = shuffleRecentCount;
    _values['soundPreset'] = soundPreset.id;
  }

  void _scheduleSave() {
    if (_store == null) return;
    _dirty = true;
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 300), flush);
  }

  /// 立即写出尚未保存的改动。
  Future<void> flush() {
    _pending?.cancel();
    _pending = null;
    final store = _store;
    if (store == null || !_dirty) return _writes;
    _dirty = false;
    final values = {
      for (final entry in _values.entries)
        if (!_pendingLegacy.contains(entry.key)) entry.key: entry.value,
    };
    late final Future<void> write;
    write = _writes.then((_) async {
      try {
        await store.save(values);
      } on Object catch (e) {
        if (identical(write, _writes)) _dirty = true;
        debugPrint('设置保存失败：$e');
      }
    });
    return _writes = write;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_dirty) unawaited(flush());
    super.dispose();
  }

  final Map<String, Object> _values = {
    // 声音与输出
    ..._androidAudioDefaults,
    'usbExclusive': true, 'bitPerfect': true, 'usbAuto': true,
    'dsdMode': LocalDsdMode.auto.name,
    'dsdModeVersion': 2.0,
    'pcmUpsampling': LocalPcmUpsamplingMode.off.name,
    'pcmVoicing': LocalPcmVoicing.reference.name,
    'pcmReconstruction': LocalPcmReconstruction.kaiser.name,
    'pauseOnUnplug': true, 'resumeOnReconnect': false,
    // 音效
    'eqOn': false, 'eqPreset': '平直', 'eqPreamp': 0.0,
    'peqEnabled': false, 'peqBands': '',
    'outputSoundProfiles': '{}', 'outputSoundBase': '{}',
    'soundSchemes': '{}', 'outputSoundDefaults': '{}', 'activeSoundScheme': '',
    'eq0': 0.0, 'eq1': 0.0, 'eq2': 0.0, 'eq3': 0.0, 'eq4': 0.0,
    'eq5': 0.0, 'eq6': 0.0, 'eq7': 0.0, 'eq8': 0.0, 'eq9': 0.0,
    'eqHasCustom': false, 'eqBase': '平直', 'eqUserPresets': '[]',
    'eqRecent': '[]', 'eqPortablePresets': '[]', 'eqPortableActive': '',
    for (var i = 0; i < 10; i++) 'eqCustom$i': 0.0,
    'headphoneOn': false, 'headphone': 'Sennheiser HD 600',
    'headphonePresetId': '', 'headphonePresetAttribution': '',
    'headphoneConfiguration': '',
    'headphoneRecent': '[]',
    'headphoneStrength': 100.0,
    'balance': 0.0, 'replayGain': '关',
    'dspLimiter': false, 'dspLimiterCeiling': -1.0,
    'dspCompressor': 'off', 'dspStereo': 'off',
    'dspCrossfeed': 0.3, 'dspHrtf': 1.0,
    'soundPresetOn': false, 'soundPreset': PlaybackSoundPreset.vocal.id,
    ..._msebDefaults,
    'channelRoutingOn': true, 'channelMode': PlaybackChannelMode.off.name,
    'channelSwap': false, 'channelConstantPower': true,
    'channelSidesOn': false,
    for (final side in ['left', 'right']) ...{
      'channel.$side.gain': 0.0,
      'channel.$side.invert': false,
      'channel.$side.delay': 0.0,
      for (final band in ['low', 'mid', 'high']) 'channel.$side.$band': 0.0,
    },
    'replayGainPreamp': 0.0, 'pcmVolume': 0.0,
    'equalLoudnessOn': false, 'equalLoudnessReference': -10.0,
    'equalLoudnessBass': 6.0, 'equalLoudnessTreble': 3.0,
    // 播放
    'restartTrackOnLaunch': false, 'hidePlayerStatusBar': false,
    'keepOutro': false, 'mediaModeButton': false, 'mediaStopButton': false,
    'scrollMiniLyrics': true,
    'outsideTranslation': false,
    'miniTranslation': false, 'centerLyrics': false,
    'estimateWordTiming': false, 'highlightRomanization': true,
    'smartTransition': false, 'trackFade': false, 'trackFadeSeconds': 1.5,
    'playPauseFade': true,
    'shuffleMode': LocalShuffleRule.avoidRecent.name, 'shuffleRecentCount': 25,
    'haptics': true,
    // Old versions saved the default button feedback for every installation.
    // A new gesture must be opted into independently of that saved value.
    'swipeTrackHaptics': false,
    keyboardShortcutsKey: false,
    // 歌词
    'aiLyricsTiming': false,
    'aiLyricsCalibrate': false,
    'aiLyricsMatch': false,
    'aiLyricsLocalOnly': true,
    'onlineLyrics': true, 'lyricsPriority': '内嵌歌词', 'lyricsSize': 22.0,
    'lyricsStyle': '流光',
    'hyperlaneSpMode': 'tunnel',
    'wordHighlight': true,
    'wordEffect': 'flow',
    'translation': true,
    'lyricsTranslationLanguage': '',
    'lyricsPronunciation': false,
    'lockLyrics': false,
    'statusLyrics': false, 'floatLyrics': false, 'miniLyrics': true,
    'btDelayOn': false, 'btDelay': 180.0,
    ...JizuraOptions.defaults,
    // 曲库
    'watchFolders': true, 'minDuration': '30 秒', 'formatTags': true,
    // 曲库标签的顺序与隐藏项，顺序空为默认顺序；流派默认隐藏。见 LibraryTabLayout。
    'openSongsOnLaunch': false, 'libraryBottomSearch': false,
    'showTrackDuration': true, 'showTrackSize': false, 'showTrackFolder': false,
    'libraryTabs': '',
    'libraryTabsOff': 'genres',
    // 互联
    'deviceName': '我的手机', 'discoverable': true, 'handoff': true,
    'syncResume': true, 'receivedPath': 'Music/ECHO', 'linkSavedDevices': '[]',
    'linkAutoReconnect': true,
    // 听歌记录
    'lastfm': false, 'listenbrainz': false,
    // 外观
    'theme': '跟随系统',
    'themePreset': '',
    'scheduledDark': false,
    'darkStart': '22:00',
    'darkEnd': '07:00', 'textSize': '标准', 'coverAccent': false,
    'motion': '完整', 'language': systemLanguage,
    'widgetBackground': 'solid', 'widgetTheme': 'system',
    // 自定义背景：图片文件名、取景（按原图归一化）、调色、遮罩与显示范围
    'bgImage': '', 'bgIntroImage': '', 'showIntroImage': true,
    'bgCropX': 0.0, 'bgCropY': 0.0, 'bgCropW': 1.0, 'bgCropH': 1.0,
    'bgBlur': 0.0, 'bgBrightness': 1.0, 'bgSaturation': 1.0, 'bgVeil': .25,
    'bgCardTint': .5,
    'bgHome': true, 'bgLibrary': true, 'bgLink': true, 'bgSettings': true,
    // 首次引导：只有读到空存档时才置为 false，见 [load]。
    'onboarded': true,
    // 关于
    'autoUpdate': true,
    'updateSource': AppUpdates.directSource,
  };

  LocalDsdMode get dsdMode {
    final saved = text('dsdMode');
    return switch (saved) {
      '转换为 PCM' => LocalDsdMode.pcm,
      'Native DSD' => LocalDsdMode.native,
      _ => LocalDsdMode.values.asNameMap()[saved] ?? LocalDsdMode.auto,
    };
  }

  LocalPcmUpsamplingMode get pcmUpsampling =>
      LocalPcmUpsamplingMode.values.asNameMap()[text('pcmUpsampling')] ??
      LocalPcmUpsamplingMode.off;

  LocalPcmVoicing get pcmVoicing =>
      LocalPcmVoicing.values.asNameMap()[text('pcmVoicing')] ??
      LocalPcmVoicing.reference;

  LocalPcmReconstruction get pcmReconstruction =>
      LocalPcmReconstruction.values.asNameMap()[text('pcmReconstruction')] ??
      LocalPcmReconstruction.kaiser;

  Object operator [](String key) => _values[key]!;
  bool flag(String key) => _values[key]! as bool;
  String text(String key) => _values[key]! as String;
  double number(String key) => (_values[key]! as num).toDouble();

  /// 蓝牙延迟补偿的毫秒数；关闭时为 0。是否正走蓝牙输出由调用方判断。
  int get bluetoothLyricsDelayMs =>
      flag('btDelayOn') ? number('btDelay').round().clamp(0, 2000) : 0;

  PlaybackSoundPreset get soundPreset =>
      PlaybackSoundPreset.fromId(text('soundPreset'));

  LocalShuffleRule get shuffleRule =>
      _shuffleRules[text('shuffleMode')] ?? LocalShuffleRule.avoidRecent;
  static final _shuffleRules = {
    ...LocalShuffleRule.values.asNameMap(),
    '完全随机': LocalShuffleRule.complete,
  };

  int get shuffleRecentCount =>
      shuffleRule.recentCount ??
      switch (number('shuffleRecentCount')) {
        0 => 0,
        100 => 100,
        _ => 25,
      };

  void setShuffleRule(LocalShuffleRule rule) {
    setAll({
      'shuffleMode': rule.name,
      'shuffleRecentCount': rule.recentCount ?? shuffleRecentCount,
    });
  }

  bool dspFailed = false;

  Map<String, Object>? _soundAudition, _appliedSoundAudition;
  Map<String, Object>? get soundAudition => _soundAudition;
  bool get soundAuditionApplied =>
      _soundAudition != null &&
      identical(_soundAudition, _appliedSoundAudition);

  set soundAudition(Map<String, Object>? values) {
    if (_disposed || identical(values, _soundAudition)) return;
    _soundAudition = values;
    _appliedSoundAudition = null;
    notifyListeners();
  }

  void confirmSoundAudition(Map<String, Object>? values) {
    if (_disposed ||
        values == null ||
        !identical(_soundAudition, values) ||
        soundAuditionApplied) {
      return;
    }
    _appliedSoundAudition = values;
    notifyListeners();
  }

  /// 按住「对比原声」时临时旁路均衡器，不写入存档。
  bool get eqAuditionBypass => _eqAuditionBypass;
  bool _eqAuditionBypass = false;
  set eqAuditionBypass(bool value) {
    if (_eqAuditionBypass == value) return;
    _eqAuditionBypass = value;
    notifyListeners();
  }

  /// 按住「对比原声」时临时旁路预设音效，不写入存档。
  bool get soundPresetAuditionBypass => _soundPresetAuditionBypass;
  bool _soundPresetAuditionBypass = false;
  set soundPresetAuditionBypass(bool value) {
    if (_soundPresetAuditionBypass == value) return;
    _soundPresetAuditionBypass = value;
    notifyListeners();
  }

  /// 按住「对比」时临时旁路耳机校正，不写入存档。
  bool get headphoneAuditionBypass => _headphoneAuditionBypass;
  bool _headphoneAuditionBypass = false;
  set headphoneAuditionBypass(bool value) {
    if (_headphoneAuditionBypass == value) return;
    _headphoneAuditionBypass = value;
    notifyListeners();
  }

  void reportDspFailure(bool failed) {
    if (dspFailed == failed) return;
    dspFailed = failed;
    notifyListeners();
  }

  Map<String, Object> backupPreferences() =>
      Map.of(_values)..remove('linkSavedDevices');

  void restorePreferences(Map<String, Object?> preferences) {
    if (_disposed) return;
    _merge({
      ..._values,
      if (preferences['miniTranslation'] is! bool &&
          preferences['outsideTranslation'] is bool)
        'miniTranslation': preferences['outsideTranslation']!,
      if (preferences['channelSidesOn'] is! bool &&
          _hasLegacyCalibration(preferences))
        'channelSidesOn': true,
      for (final entry in preferences.entries)
        if (entry.key != 'linkSavedDevices' && entry.value != null)
          entry.key: entry.value!,
    });
    notifyListeners();
    _scheduleSave();
  }

  void setAll(Map<String, Object> changes) {
    if (changes['language'] case final String language) {
      changes = {...changes, 'language': normalizeAppLanguage(language)};
    }
    final claimed = changes.keys.any(_pendingLegacy.contains);
    _pendingLegacy.removeAll(changes.keys);
    if (!claimed && changes.entries.every((e) => _values[e.key] == e.value)) {
      return;
    }
    _values.addAll(changes);
    notifyListeners();
    _scheduleSave();
  }

  void set(String key, Object value) {
    if (key == 'language') {
      setAll({key: value});
      return;
    }
    if (key == 'headphone' && text('headphonePresetId').isNotEmpty) {
      setAll({
        key: value,
        'headphonePresetId': '',
        'headphonePresetAttribution': '',
        'headphoneConfiguration': '',
      });
      return;
    }
    if (!_pendingLegacy.remove(key) && _values[key] == value) return;
    _values[key] = value;
    notifyListeners();
    _scheduleSave();
  }

  AppLook get look => (
    textScale: switch (text('textSize')) {
      '小' => .92,
      '大' => 1.1,
      _ => 1.0,
    },
    motion: text('motion'),
    language: text('language'),
  );
}

class SettingsScope extends InheritedNotifier<SettingsController> {
  const SettingsScope({
    super.key,
    required SettingsController settings,
    required super.child,
  }) : super(notifier: settings);

  static SettingsController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()!.notifier!;

  static SettingsController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()?.notifier;

  static SettingsController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsScope>()!.notifier!;
}
