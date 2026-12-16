import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../design/cover_art.dart';
import '../features/connect/pc_lyrics.dart';
import '../features/library/track.dart';
import '../features/lyrics/formats/lyrics_parser.dart';
import '../features/lyrics/lyric_line.dart';

/// 从 ECHO PC 曲库导出的一首真实曲目及其歌词。
@immutable
class PreviewSong {
  const PreviewSong(this.track, this.lyrics);
  final Track track;
  final List<LyricLine> lyrics;
}

/// 网页样例里的真实曲目：真实标题、封面和歌词，用来看歌词样式的实际效果。
///
/// 由 `tool/export_preview_songs.py` 从 PC 曲库写到 `web/preview-songs/`（不入库），
/// 只随网页构建发布。目录不存在、不是网页或读取失败时为空，样例照旧用自拟歌词。
abstract final class PcPreviewSongs {
  static List<PreviewSong> songs = const [];

  static List<Track> get tracks => [for (final s in songs) s.track];

  static List<LyricLine>? lyricsFor(String trackId) {
    for (final song in songs) {
      if (song.track.id == trackId && song.lyrics.isNotEmpty) {
        return song.lyrics;
      }
    }
    return null;
  }

  /// 播放页第一首从歌词已经开始的位置放起。
  static Duration startAt(PreviewSong song) {
    final timed = song.lyrics.where((l) => l.at > Duration.zero).toList();
    return timed.isEmpty
        ? const Duration(seconds: 40)
        : timed[timed.length ~/ 4].at;
  }

  static Future<void> load() async {
    if (!kIsWeb) return;
    final base = Uri.base.replace(fragment: '').resolve('preview-songs/');
    try {
      final response = await http
          .get(base.resolve('songs.json'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return;
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      songs = [
        for (final raw in (json['songs'] as List? ?? const []))
          if (raw is Map<String, Object?>) _song(raw, base),
      ];
    } on Object {
      songs = const [];
    }
  }

  static PreviewSong _song(Map<String, Object?> raw, Uri base) {
    final id = 'pc-preview-${raw['id']}';
    final title = raw['title'] as String? ?? '';
    final rate = (raw['sampleRate'] as num?)?.toInt();
    final cover = raw['cover'] as String?;
    Future<Uint8List?>? bytes;
    return PreviewSong(
      Track(
        id: id,
        title: title,
        artist: raw['artist'] as String? ?? '',
        album: raw['album'] as String? ?? '',
        duration: Duration(milliseconds: (raw['durationMs'] as num).round()),
        quality: _quality(
          raw['codec'] as String? ?? '',
          rate,
          (raw['bitDepth'] as num?)?.toInt(),
          (raw['bitrate'] as num?)?.toInt(),
        ),
        cover: CoverArt(
          id.hashCode,
          loadBytes: cover == null
              ? null
              : (_) => bytes ??= http
                    .get(base.resolve(cover))
                    .then<Uint8List?>(
                      (r) => r.statusCode == 200 ? r.bodyBytes : null,
                    )
                    .catchError((Object _) => null),
        ),
        indexKey: _indexKey(title),
        folder: 'ECHO PC',
        albumArtist: raw['albumArtist'] as String?,
        favorite: raw['liked'] == true,
        playCount: (raw['plays'] as num?)?.toInt() ?? 0,
        sampleRateHz: rate,
        trackNumber: (raw['trackNo'] as num?)?.toInt(),
        discNumber: (raw['discNo'] as num?)?.toInt(),
      ),
      _lyrics(raw['lyrics']),
    );
  }

  static List<LyricLine> _lyrics(Object? raw) => switch (raw) {
    {'kind': 'lrc', 'text': final String text} => _parse(text),
    final Map<String, Object?> response => pcLyricsFromResponse(response),
    _ => const [],
  };

  static List<LyricLine> _parse(String text) {
    try {
      return LyricsParser.parse(text, fileName: 'preview.lrc').lines;
    } on Exception {
      return const [];
    }
  }

  static AudioQuality _quality(String codec, int? rate, int? depth, int? kbps) {
    final upper = codec.toUpperCase();
    if (upper.contains('DSD')) return const AudioQuality.dsd('DSD64');
    final name = switch (upper) {
      'PCM' => 'WAV',
      'VORBIS' => 'OGG',
      _ => upper,
    };
    const lossless = {'FLAC', 'ALAC', 'WAV', 'APE', 'WAVPACK', 'TAK', 'AIFF'};
    if (!lossless.contains(name)) {
      return AudioQuality.lossy(name, kbps == null ? '' : '${kbps ~/ 1000}k');
    }
    if ((depth ?? 16) > 16 || (rate ?? 44100) > 48000) {
      final khz = (rate ?? 44100) / 1000;
      final spec = khz == khz.roundToDouble()
          ? khz.round().toString()
          : khz.toString();
      return AudioQuality.hiRes('${depth ?? 24}/$spec', codec: name);
    }
    return AudioQuality.lossless(name);
  }

  static String _indexKey(String title) {
    final first = title.replaceAll(
      RegExp(r'^[^\p{L}\p{N}]+', unicode: true),
      '',
    );
    if (first.isEmpty) return '#';
    final c = first[0].toUpperCase();
    return RegExp('[A-Z]').hasMatch(c) ? c : '#';
  }
}
