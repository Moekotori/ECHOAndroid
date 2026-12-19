import 'dart:async';

import 'package:echo_platform/echo_platform.dart';

import '../features/library/track.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/player/player_controller.dart';
import '../features/settings/settings_controller.dart';

/// Shares line times with the native service, which schedules presentation.
class PlaybackLyricsSync {
  PlaybackLyricsSync(this.player, this.settings, this.load);

  final PlayerController player;
  final SettingsController settings;
  final Future<List<LyricLine>> Function(Track) load;
  static const _platform = PlaybackLyricsPresentation();
  (bool, bool, bool, int)? _options;
  String? _sharedPriority;
  (String, String, bool, bool, String, bool)? _lyricsFor;
  var _request = 0;

  void start({required bool background}) {
    settings.addListener(_sync);
    player.addListener(_sync);
    setBackground(background);
    _sync();
  }

  void dispose() {
    settings.removeListener(_sync);
    player.removeListener(_sync);
    _request++;
  }

  void setBackground(bool background) =>
      unawaited(_quiet(() => _platform.setBackground(background)));

  void refresh(String trackId) {
    if (_lyricsFor?.$1 != trackId) return;
    _lyricsFor = null;
    _sync();
  }

  void _sync() {
    final options = (
      settings.flag('lockLyrics'),
      settings.flag('statusLyrics'),
      settings.flag('floatLyrics'),
      // 是否正走蓝牙由原生服务按当前输出判断。
      settings.bluetoothLyricsDelayMs,
    );
    if (options != _options) {
      _options = options;
      unawaited(
        _quiet(
          () => _platform.setOptions(
            notification: options.$1,
            status: options.$2,
            floating: options.$3,
            bluetoothDelayMs: options.$4,
          ),
        ),
      );
    }
    final track = player.track;
    final id = player.nativeState.trackId;
    final priority = switch (settings.text('lyricsPriority')) {
      '网络歌词' => 'online',
      '同名 .lrc 文件' => 'file',
      _ => 'embedded',
    };
    if (_sharedPriority != priority) {
      _sharedPriority = priority;
      unawaited(
        _quiet(
          () => const LocalLibraryFiles().setSharedLyricsPriority(priority),
        ),
      );
    }
    final enabled = options.$1 || options.$2 || options.$3;
    final key = enabled && track != null && id != null
        ? (
            id,
            priority,
            settings.flag('onlineLyrics'),
            player.nativeState.sourceMetadataReady,
            settings.text('lyricsTranslationLanguage'),
            settings.flag('outsideTranslation'),
          )
        : null;
    if (key == _lyricsFor) return;
    _lyricsFor = key;
    final request = ++_request;
    if (key == null || track == null) {
      unawaited(_quiet(() => _platform.setLyrics(null, const [])));
      return;
    }
    unawaited(
      _quiet(() async {
        final lines = await load(track);
        if (request != _request) return;
        await _platform.setLyrics(key.$1, [
          for (final line
              in lines
                  .where((line) => !line.at.isNegative && !line.background)
                  .take(4000))
            {
              'atMs': line.at.inMilliseconds,
              'text': line.text,
              'translation': line.translationFor(key.$5),
            },
        ], notificationTranslation: key.$6);
      }),
    );
  }

  static Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } on Exception {
      // The app may detach while the audio service continues playback.
    }
  }
}
