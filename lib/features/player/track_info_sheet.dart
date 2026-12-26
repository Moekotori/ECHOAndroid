import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../library/device_track.dart';
import '../library/track.dart';
import '../library/track_playlists.dart';
import '../library/track_details.dart';
import '../lyrics/lyric_line.dart';
import 'player_sheet.dart';

/// 播放设置里的「曲目信息」：音质、曲目标签、文件和歌词。
void showTrackInfo(
  BuildContext context,
  Track track, {
  required List<LyricLine> lyrics,
  bool lyricsLoading = false,
  LocalPlaybackSnapshot? playback,
}) {
  final state = playback?.trackId == track.id ? playback : null;
  late final details = state == null
      ? null
      : LocalMusicLibrary.device?.readTrackDetails(track.id);
  final library = LocalMusicLibrary.device;
  final local =
      state != null &&
      state.navidromeSong == null &&
      state.linkTrackId == null &&
      !PluginSourceMedia.isPluginTrack(track.id) &&
      !track.id.startsWith('cloud:') &&
      !track.id.startsWith('incoming:');
  // The caller can be the settings sheet that has just popped.
  final navigator = Navigator.of(context, rootNavigator: true);
  showPlayerSheet<void>(
    context,
    title: context.l10n.trackInfo,
    builder: (context) => FutureBuilder<LocalMusicTrack?>(
      future: details,
      builder: (context, snapshot) => _Body(
        track: track,
        details: switch (snapshot.data) {
          final local? => displayDeviceTrack(local),
          null => track,
        },
        playback: state,
        onMembership: local && library != null
            ? () {
                Navigator.of(context).pop();
                final owner = navigator.overlay?.context;
                if (owner != null && owner.mounted) {
                  showTrackPlaylists(owner, library, track);
                }
              }
            : null,
        lyrics: lyrics,
        lyricsLoading: lyricsLoading,
      ),
    ),
  );
}

/// 歌词概况。只列这份歌词确实带有的内容。
List<(String, String)> lyricDetailRows(
  AppLocalizations l10n,
  List<LyricLine> lines,
) {
  final sung = [
    for (final line in lines)
      if (line.text.trim().isNotEmpty) line,
  ];
  if (sung.isEmpty) return const [];
  final timing = sung.every((l) => l.at == LyricLine.untimed)
      ? l10n.lyricsNoTiming
      : sung.any((l) => l.hasWords)
      ? l10n.lyricsWordTiming
      : l10n.lyricsLineTiming;
  final languages = <String>{
    for (final line in sung)
      for (final alternate in line.alternates)
        if (alternate.role == 'translation')
          if (alternate.language case final language? when language.isNotEmpty)
            language,
  }.toList()..sort();
  final translated = sung.any(
    (l) =>
        l.translation != null ||
        l.alternates.any((a) => a.role == 'translation'),
  );
  final singers = <String>{
    for (final line in sung)
      if (line.speaker?.trim() case final s? when s.isNotEmpty) s,
  };
  return [
    (l10n.lyricsTiming, timing),
    (l10n.lyricsLineCount, l10n.lyricsLineCountValue(sung.length)),
    if (translated)
      (
        l10n.translation,
        languages.isEmpty ? l10n.lyricsIncluded : languages.join(' · '),
      ),
    if (sung.any((l) => l.pronunciation != null))
      (l10n.lyricsPronunciation, l10n.lyricsIncluded),
    if (singers.isNotEmpty) (l10n.lyricsSingers, singers.join(' · ')),
  ];
}

class _Body extends StatelessWidget {
  const _Body({
    required this.track,
    required this.details,
    required this.playback,
    required this.onMembership,
    required this.lyrics,
    required this.lyricsLoading,
  });
  final Track track;
  final Track details;
  final LocalPlaybackSnapshot? playback;
  final VoidCallback? onMembership;
  final List<LyricLine> lyrics;
  final bool lyricsLoading;

  static const _labelWidth = 96.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final byline = [
      details.artist,
      details.album,
    ].where((s) => s.isNotEmpty).join(' · ');
    final audioRows = trackAudioRows(
      l10n,
      details,
      sourceSampleRateHz: playback?.sourceSampleRateHz,
      playedDuration: switch (playback?.duration) {
        final duration? when duration > Duration.zero => duration,
        _ => null,
      },
    );
    final tagRows = trackTagRows(l10n, details);
    final fileRows = trackFileRows(l10n, details);
    final lyricRows = lyricDetailRows(l10n, lyrics);
    const inset = EdgeInsets.symmetric(horizontal: 24);
    Widget rows(List<(String, String)> entries) => Padding(
      padding: inset,
      child: DetailTable(rows: entries, labelWidth: _labelWidth),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: inset,
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 48,
                  child: CoverImage(track.cover, radius: 8),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        track.title,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 21 / 15.5,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                      if (byline.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            byline,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: c.fg2),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (onMembership != null)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(l10n.playlistMembership),
                trailing: const Icon(Icons.chevron_right),
                onTap: onMembership,
              ),
            ),
          if (audioRows.isNotEmpty) ...[
            SheetLabel(l10n.audioQuality),
            rows(audioRows),
          ],
          if (tagRows.isNotEmpty) ...[
            SheetLabel(l10n.tagSectionTrack),
            rows(tagRows),
          ],
          if (fileRows.isNotEmpty) ...[
            SheetLabel(l10n.trackInfoFileSection),
            rows(fileRows),
          ],
          SheetLabel(l10n.lyrics),
          if (lyricRows.isNotEmpty)
            rows(lyricRows)
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 3),
              child: Text(
                lyricsLoading ? l10n.chatLyricsLoading : l10n.noLyricsShort,
                style: TextStyle(fontSize: 13, color: c.fg3),
              ),
            ),
        ],
      ),
    );
  }
}
