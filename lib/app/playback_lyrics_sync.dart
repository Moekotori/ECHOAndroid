import 'dart:async';

import 'package:echo_platform/echo_platform.dart';

import '../features/library/track.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/player/lyrics_source.dart';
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
  ({String id, LyricsSource source, String language, bool translation})?
  _lyricsFor;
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
            id: id,
            source: lyricsSource(track, player, settings),
            language: settings.text('lyricsTranslationLanguage'),
            translation: settings.flag('outsideTranslation'),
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
        await _platform.setLyrics(
          key.id,
          _presentationLines(lines, key.language),
          notificationTranslation: key.translation,
        );
      }),
    );
  }

  // Android 按下一条的开始时间唤醒。明确的间奏和曲尾用空行清屏，
  // 同时保留所有原有行的额度，避免过长的文档因新增空行丢失末段。
  static List<Map<String, Object?>> _presentationLines(
    List<LyricLine> lines,
    String language,
  ) {
    const limit = 4000;
    final lead = lines
        .where((line) => !line.at.isNegative && !line.background)
        .take(limit)
        .toList();
    var remaining = limit - lead.length;
    final rows = <Map<String, Object?>>[];
    for (final (i, line) in lead.indexed) {
      // Keep a single gap marker so the system card can retain the previous
      // lyric while floating lyrics still clear at the exact end time.
      final text = line.text.trim();
      if (text.isEmpty && (rows.isEmpty || rows.last['text'] == '')) {
        continue;
      }
      rows.add({
        'atMs': line.at.inMilliseconds,
        'text': text,
        'translation': line.secondaryCaption(language),
      });
      if (remaining == 0 || text.isEmpty) continue;
      final next = lead.elementAtOrNull(i + 1)?.at;
      final end =
          line.end ?? (next == null ? line.words.lastOrNull?.end : null);
      if (end != null && end > line.at && (next == null || end < next)) {
        rows.add({'atMs': end.inMilliseconds, 'text': ''});
        remaining--;
      }
    }
    return rows;
  }

  static Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } on Exception {
      // The app may detach while the audio service continues playback.
    }
  }
}
