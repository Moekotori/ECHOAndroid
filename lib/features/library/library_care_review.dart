import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyric_tool_dialog.dart';
import 'library_care.dart';

String issueName(AppLocalizations l, CareIssue issue) => switch (issue) {
  CareIssue.cover => l.careCover,
  CareIssue.lyrics => l.careLyrics,
  CareIssue.plain => l.lyricsNoTiming,
  CareIssue.lines => l.careLines,
  CareIssue.tags => l.careTags,
  CareIssue.duplicate => l.careDuplicates,
  CareIssue.mismatch => l.careMismatch,
  CareIssue.protected => l.careProtected,
  CareIssue.failed => l.careFailed,
};
String resultName(AppLocalizations l, CareResult result) => switch (result) {
  CareResult.ready => l.careReliable,
  CareResult.review => l.careReview,
  CareResult.unmatched => l.careNotFound,
  CareResult.skipped => l.careSkip,
  CareResult.saved => l.careSaved,
  CareResult.savedNoCover => l.careSavedNoCover,
  CareResult.failed => l.careFailed,
};

class CareReviewTile extends StatelessWidget {
  const CareReviewTile(this.care, this.review, {super.key});
  final LibraryCare care;
  final CareReview review;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final track = review.row.track;
    final choices = review.choices;
    final c = EchoColors.of(context);
    final icon = review.lyrics ? Icons.lyrics_outlined : Icons.album_outlined;
    return ListTile(
      leading: Icon(
        switch (review.result) {
          CareResult.saved ||
          CareResult.savedNoCover => Icons.check_circle_outline_rounded,
          CareResult.failed => Icons.error_outline_rounded,
          _ => icon,
        },
        color: review.result == CareResult.failed
            ? EchoColors.danger
            : choices.isEmpty
            ? c.fg2
            : lyricToolAccent(c),
      ),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          track.artist,
          resultName(l, review.result),
          if (choices.firstOrNull?.percent case final p?) l.aiRankValue(p),
          if (choices.firstOrNull?.release case final r?) r.album,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: choices.isNotEmpty
          ? const Icon(Icons.chevron_right_rounded)
          : null,
      onTap: choices.isEmpty
          ? null
          : () async {
              final item = await showEchoDialog<CareChoice>(
                context: context,
                builder: (context) => LyricToolDialog(
                  title: track.title,
                  icon: icon,
                  subtitle: track.artist,
                  content: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l.careNotice,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      for (final choice in choices) ...[
                        const Divider(),
                        if (choice.release case final release?) ...[
                          Text(
                            release.description,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final pair in release.patch.entries)
                            Text(
                              '${switch (pair.key) {
                                'artist' => l.artist,
                                'album' => l.tagAlbum,
                                'albumArtist' => l.tagAlbumArtist,
                                'year' => l.year,
                                'genre' => l.genre,
                                'trackNumber' => l.trackNumber,
                                'discNumber' => 'Disc',
                                _ => pair.key,
                              }} · ${pair.value}',
                            ),
                          if (release.cover)
                            FutureBuilder(
                              future: care.sources.cover(release.id),
                              builder: (context, snapshot) {
                                if (snapshot.hasData) {
                                  return Image.memory(
                                    snapshot.data!,
                                    height: 120,
                                    width: 120,
                                    cacheWidth: 300,
                                    errorBuilder: (_, _, _) =>
                                        Text(l.careFailed),
                                  );
                                }
                                if (snapshot.hasError) {
                                  return Text(l.careFailed);
                                }
                                return snapshot.connectionState ==
                                        ConnectionState.done
                                    ? Text(l.careNotFound)
                                    : const LinearProgressIndicator();
                              },
                            ),
                        ] else ...[
                          Text(
                            [
                              choice.label,
                              if (choice.percent case final p?)
                                l.aiRankValue(p),
                            ].join(' · '),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          if (choice.aligned)
                            LyricTimingPreview(choice.lines)
                          else
                            for (final line in choice.lines)
                              Text(
                                line,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          const SizedBox(height: 6),
                        ],
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            onPressed: () => Navigator.pop(context, choice),
                            child: Text(l.save),
                          ),
                        ),
                      ],
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l.cancel),
                    ),
                  ],
                ),
              );
              if (item != null && context.mounted && !care.disposed) {
                await care.save({review: item});
              }
            },
    );
  }
}
