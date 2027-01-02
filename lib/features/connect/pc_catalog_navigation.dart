import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';

class PcLookup {
  const PcLookup({
    this.offset,
    this.trackId,
    this.initial,
    this.random = false,
  });
  final int? offset;
  final String? trackId, initial;
  final bool random;
}

class PcCatalogNavigation extends StatelessWidget {
  const PcCatalogNavigation({
    super.key,
    required this.kind,
    required this.trackId,
    required this.enabled,
    required this.start,
    required this.size,
    required this.total,
    required this.onJump,
    required this.showLetters,
  });
  final LinkCatalogKind kind;
  final String? trackId;
  final bool enabled, showLetters;
  final int start, size, total;
  final ValueChanged<PcLookup> onJump;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final id = (int.tryParse(trackId ?? '') ?? 0) > 0 ? trackId : null;
    Widget button(IconData icon, String label, PcLookup lookup) => IconButton(
      tooltip: label,
      icon: Icon(icon, size: 20),
      onPressed: enabled ? () => onJump(lookup) : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              start == 0 ? '$total' : '${start + 1} / $total',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          if (start > 0) ...[
            button(
              Icons.vertical_align_top,
              l.backToTop,
              const PcLookup(offset: 0),
            ),
            button(
              Icons.arrow_upward,
              l.previousPage,
              PcLookup(offset: math.max(0, (start - 1) ~/ size * size)),
            ),
          ],
          if (id != null)
            button(
              Icons.my_location,
              l.locateNowPlaying,
              PcLookup(trackId: id),
            ),
          if (kind == LinkCatalogKind.songs && total > 1)
            button(
              Icons.casino_outlined,
              l.pcPickRandom,
              PcLookup(random: true, trackId: id),
            ),
          if (showLetters && total > 0)
            IconButton(
              tooltip: l.jumpByLetter,
              icon: const Icon(Icons.sort_by_alpha, size: 20),
              onPressed: !enabled
                  ? null
                  : () async {
                      final letter = await showEchoSheet<String>(
                        context,
                        builder: (sheet) => SheetFrame(
                          title: l.jumpByLetter,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final value
                                      in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(sheet, value),
                                      child: Text(value),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                      if (context.mounted && letter != null) {
                        onJump(PcLookup(initial: letter));
                      }
                    },
            ),
        ],
      ),
    );
  }
}

class PcCatalogFacts extends StatelessWidget {
  const PcCatalogFacts(this.facts, {super.key});
  final Map<String, dynamic> facts;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final summary = <String>[
      if (facts['year'] case final int y when y > 0) '$y',
      if (facts['albumCount'] case final int n) l.albumListCount(n),
      if (facts['trackCount'] case final int n when n > 0) l.trackCount(n),
      if (facts['duration'] case final num s when s > 0)
        formatDuration(Duration(seconds: s.round())),
      if (facts['quality'] case final String v when v.isNotEmpty) v,
      if (facts['rating'] case final int r when r > 0 && r <= 5) '★' * r,
      if (facts['likedCount'] case final int n when n > 0)
        '${l.libraryFavorites} $n',
      if (facts['playCount'] case final int n when n > 0) '${l.playCount} $n',
      if (facts['genres'] case final List values)
        ...values.whereType<String>().take(6),
    ].join(' · ');
    final description = (facts['description'] as String?)?.trim() ?? '';
    if (description.isNotEmpty) {
      return ExpansionTile(
        title: Text(summary.isEmpty ? l.libraryArtists : summary),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [Text(description)],
      );
    }
    if (summary.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(summary, style: Theme.of(context).textTheme.bodyMedium),
    );
  }
}
