import 'dart:async';

import 'package:echo_platform/echo_platform.dart';

import '../library/track.dart';
import '../player/lyrics_source.dart';
import '../player/player_controller.dart';
import '../settings/settings_controller.dart';
import 'device_lyrics.dart';
import 'lyric_line.dart';
import 'lyric_matches.dart';

typedef _Key = (LyricsSource, bool, bool, bool, bool);

/// The player owns a single, transient override. No selection, sidecar or
/// personal offset is written by playback. Widgets and the foreground service
/// reload through the regular lyrics revision, including after an opt-out.
class AutomaticLyrics {
  AutomaticLyrics(this.player, this.settings, this.library, this.load);
  final PlayerController player;
  final SettingsController settings;
  final LocalMusicLibrary library;
  final Future<List<LyricLine>> Function(Track) load;
  static const files = LocalLibraryFiles();

  Timer? _timer;
  String? _request;
  _Key? _active;
  List<LyricLine>? _overlay;
  bool _disposed = false;
  int _generation = 0;

  void start() {
    settings.addListener(_sync);
    player.addListener(_sync);
    _sync();
  }

  void dispose() {
    _disposed = true;
    player.removeListener(_sync);
    settings.removeListener(_sync);
    _cancel();
  }

  void _cancel() {
    _generation++;
    _timer?.cancel();
    LyricRanking.cancel(_request);
    _request = null;
    _overlay = null;
    _active = null;
  }

  _Key? _key(Track? track) {
    if (track == null ||
        track.id.contains('#cue:') ||
        track.duration.inSeconds > 900) {
      return null;
    }
    final onlyLocal = settings.flag('aiLyricsLocalOnly');
    if (!player.isLocalLibraryTrack &&
        (onlyLocal || !track.id.startsWith('incoming:'))) {
      return null;
    }
    final fill = settings.flag('aiLyricsTiming');
    final calibrate = settings.flag('aiLyricsCalibrate');
    final match =
        settings.flag('aiLyricsMatch') &&
        settings.flag('onlineLyrics') &&
        player.isLocalLibraryTrack;
    if (!fill && !calibrate && !match) return null;
    return (
      lyricsSource(track, player, settings),
      fill,
      calibrate,
      match,
      onlyLocal,
    );
  }

  List<LyricLine>? forTrack(Track track) =>
      _overlay != null && _active == _key(track) ? _overlay : null;

  void _sync() {
    final track = player.track;
    final key = _key(track);
    if (key == _active) return;
    final clear =
        _overlay != null &&
        track?.id == _active?.$1.id &&
        player.lyricsRevision == _active?.$1.revision;
    _cancel();
    if (clear && track != null) {
      player.refreshLyrics(track.id);
      return;
    }
    _active = key;
    if (key == null || track == null) return;
    final token = _generation;
    _timer = Timer(
      const Duration(milliseconds: 550),
      () => _run(track, key, token),
    );
  }

  Future<void> _run(Track track, _Key key, int token) async {
    final id = track.id;
    final local = player.isLocalLibraryTrack;
    bool current() =>
        !_disposed &&
        token == _generation &&
        key == _active &&
        key == _key(player.track);
    Future<bool> protected() async =>
        local &&
        (await files.lyricsSelection(id) != null ||
            await const EchoLocalSync().lyricsOffset(id) != 0 ||
            await files.lyricsCalibration(id) != null);
    try {
      if (!current() ||
          await files.lyricAlignmentStatus() != 'ready' ||
          !current() ||
          await protected() ||
          !current()) {
        return;
      }
      final original = await load(track);
      if (!current()) return;
      final leads = original.where(
        (line) => !line.background && line.text.trim().isNotEmpty,
      );
      if (!key.$4 &&
          !(key.$2 && leads.any((e) => !e.hasWords) ||
              key.$3 && leads.any((e) => e.hasWords))) {
        return;
      }
      final request = 'play-$token-${DateTime.now().microsecondsSinceEpoch}';
      _request = request;
      var ranking = await LyricRanking.compare(
        id,
        request,
        current: original,
        background: true,
      );
      if (!current()) return;
      if (key.$4 && ranking.original?.reliable != true) {
        final alternatives = await files.searchTrackLyrics(
          id,
          builtInOnly: true,
        );
        if (!current()) return;
        ranking = await LyricRanking.compare(
          id,
          request,
          current: original,
          alternatives: alternatives,
          background: true,
          duration: track.duration,
        );
      }
      final match = ranking.best;
      if (!current() || match == null) return;
      final changed = match.aligned(calibrate: key.$3, fill: key.$2);
      final preview = changed == null
          ? match.candidate?.lyrics.preview
          : await library.previewLyrics(changed.json, fileName: 'Lyrics.json');
      final lines = DeviceLyrics.displayLines(preview);
      if (lines.isEmpty || !current() || await protected() || !current()) {
        return;
      }
      _overlay = lines;
      // Advance our own key before notifying the player. A revision from
      // any other caller is an edit and invalidates the override.
      final source = key.$1;
      _active = (
        (
          id: id,
          title: source.title,
          artist: source.artist,
          album: source.album,
          duration: source.duration,
          ready: source.ready,
          priority: source.priority,
          online: source.online,
          revision: source.revision + 1,
        ),
        key.$2,
        key.$3,
        key.$4,
        key.$5,
      );
      player.refreshLyrics(id);
    } on Exception {
      // Analysis is optional. A failed read or cancelled task keeps the
      // source already on screen and never interferes with playback.
    } finally {
      if (token == _generation) _request = null;
    }
  }
}
