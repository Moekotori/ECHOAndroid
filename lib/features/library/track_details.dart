import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import 'track.dart';

/// 曲目的标签字段，只列确实有值的。[source] 为空时不列来源。
List<(String, String)> trackDetailRows(
  AppLocalizations l10n,
  Track track, {
  LibrarySource? source,
}) => [
  ...trackAudioRows(l10n, track),
  ...trackTagRows(l10n, track),
  ...trackFileRows(l10n, track),
  if (source != null)
    (
      l10n.sources,
      source.kind == SourceKind.pc
          ? l10n.sourceStream(source.name)
          : source.displayName(l10n),
    ),
];

List<(String, String)> trackAudioRows(
  AppLocalizations l10n,
  Track track, {
  int? sourceSampleRateHz,
  Duration? playedDuration,
}) {
  final q = track.quality;
  final rate = track.sampleRateHz ?? sourceSampleRateHz;
  final dsdContainer = track.dsdContainer;
  final duration = playedDuration ?? track.duration;
  final format = dsdContainer != null
      ? [dsdContainer, if (q.spec != dsdContainer) q.spec, '1 bit'].join(' · ')
      : [
          q.codec,
          q.spec,
          if (q.mqa) 'MQA',
        ].where((part) => part.isNotEmpty).join(' · ');
  return [
    if (format.isNotEmpty) (l10n.format, format),
    if (rate != null && rate > 0)
      (
        l10n.sampleRate,
        dsdContainer != null
            ? '${(rate / 1000000).toString()} MHz'
            : '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz',
      ),
    if (track.channelCount case final channels?) (l10n.channel, '$channels'),
    if (duration > Duration.zero) (l10n.duration, formatDuration(duration)),
  ];
}

List<(String, String)> trackTagRows(AppLocalizations l10n, Track track) => [
  if (track.albumArtist?.trim() case final value? when value.isNotEmpty)
    (l10n.tagAlbumArtist, value),
  if (track.composer?.trim() case final value? when value.isNotEmpty)
    (l10n.composer, value),
  if (track.genre.trim() case final value when value.isNotEmpty)
    (l10n.genre, value),
  if (track.year case final value? when value > 0) (l10n.year, '$value'),
  if (track.trackNumber case final value? when value > 0)
    (l10n.trackNumber, '$value'),
  if (track.discNumber case final value? when value > 0)
    (l10n.tagDiscNumber, '$value'),
  if (track.playCount > 0)
    (l10n.playCount, l10n.playCountValue(track.playCount)),
];

List<(String, String)> trackFileRows(AppLocalizations l10n, Track track) => [
  if (track.fileName?.trim() case final value? when value.isNotEmpty)
    (l10n.fileName, value),
  if (track.sizeBytes case final bytes? when bytes > 0)
    (l10n.fileSize, formatTrackSize(l10n, bytes)),
  if (track.folder.trim() case final value when value.isNotEmpty)
    (l10n.folders, value),
];

String formatTrackSize(AppLocalizations l10n, int bytes) {
  final (value, unit) = switch (bytes) {
    >= 1000000000 => (bytes / 1000000000, 'GB'),
    >= 1000000 => (bytes / 1000000, 'MB'),
    >= 1000 => (bytes / 1000, 'KB'),
    _ => (bytes, 'B'),
  };
  return '${NumberFormat('0.#', l10n.intlLocale).format(value)} $unit';
}

/// 两列的字段表：左侧淡色标签定宽，右侧值可选中复制。
class DetailTable extends StatelessWidget {
  const DetailTable({super.key, required this.rows, this.labelWidth = 64});
  final List<(String, String)> rows;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Column(
      children: [
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(k, style: TextStyle(fontSize: 13, color: c.fg3)),
                ),
                Expanded(
                  child: SelectableText(
                    v,
                    style: TextStyle(fontSize: 13, color: c.fg2),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
