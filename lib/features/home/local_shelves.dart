import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import '../library/track.dart';
import 'home_feed.dart';
import '../../l10n/localization.dart';

/// 「常听的艺人」：横向圆形头像，下面是名字和本周次数。
class ArtistShelf extends StatelessWidget {
  const ArtistShelf({super.key, required this.artists, required this.onTap});
  final List<FeedArtist> artists;
  final ValueChanged<FeedArtist> onTap;

  @override
  Widget build(BuildContext context) {
    if (!useTabletLandscape(context)) return _row(context, 72, 72, 14);
    // 平板横屏把艺人在整行里均匀排开，头像加大。
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 14.0;
        final slot = fillRowExtent(
          box.maxWidth - 32,
          artists.length,
          min: 124,
          gap: gap,
        );
        return _row(context, slot, (slot - 24).clamp(72.0, 96.0), gap);
      },
    );
  }

  Widget _row(BuildContext context, double slot, double avatar, double gap) {
    final c = EchoColors.of(context);
    final scale = MediaQuery.textScalerOf(context);
    final name = (scale.scale(13) * 18 / 13).ceilToDouble();
    final count = (scale.scale(11.5) * 16 / 11.5).ceilToDouble();
    return SizedBox(
      height: avatar + 26 + name + count,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        itemCount: artists.length,
        separatorBuilder: (_, _) => SizedBox(width: gap),
        itemBuilder: (context, i) {
          final a = artists[i];
          return Pressable(
            scale: .95,
            semanticLabel: context.l10n.artistPlaysThisWeek(
              a.name,
              context.l10n.playCountValue(a.plays),
            ),
            onTap: () => onTap(a),
            child: SizedBox(
              width: slot,
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: avatar,
                    child: ClipOval(child: CoverImage(a.cover, radius: 0)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      fontWeight: FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                  Text(
                    context.l10n.playCountValue(a.plays),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 16 / 11.5,
                      color: c.fg3,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 本机曲库按音质分档：一条分段比例条，下面是不带卡片的图例行，点行进入对应筛选。
class QualityGrid extends StatelessWidget {
  const QualityGrid({super.key, required this.counts, required this.onTap});
  final Map<QualityTier, int> counts;
  final ValueChanged<QualityTier> onTap;

  /// 同一灰阶的四档深浅，从高规格到有损逐级变淡。
  static const _shades = [1.0, .62, .36, .18];

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final order = [
      (QualityTier.hiRes, 'Hi-Res', l10n.hiResDetail),
      (QualityTier.dsd, 'DSD', l10n.nativeDsd),
      (QualityTier.lossless, l10n.lossless, 'FLAC · ALAC · WAV'),
      (QualityTier.lossy, l10n.lossy, 'MP3 · AAC'),
    ];
    final rows = [
      for (final (i, (tier, label, hint)) in order.indexed)
        if ((counts[tier] ?? 0) > 0)
          (
            tier,
            label,
            hint,
            counts[tier]!,
            c.fg.withValues(alpha: _shades[i]),
          ),
    ];
    final total = rows.fold(0, (a, r) => a + r.$4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Row(
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      // 极少的档位也留一小段，免得看不见。
                      flex: total == 0
                          ? 1
                          : (r.$4 * 1000 ~/ total).clamp(12, 1000),
                      child: ColoredBox(
                        color: r.$5,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final (i, r) in rows.indexed)
            _QualityRow(
              label: r.$2,
              hint: r.$3,
              count: r.$4,
              color: r.$5,
              divider: i < rows.length - 1,
              onTap: () => onTap(r.$1),
            ),
        ],
      ),
    );
  }
}

class _QualityRow extends StatelessWidget {
  const _QualityRow({
    required this.label,
    required this.hint,
    required this.count,
    required this.color,
    required this.divider,
    required this.onTap,
  });
  final String label, hint;
  final int count;
  final Color color;
  final bool divider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .985,
      semanticLabel: context.l10n.itemSummary(
        label,
        context.l10n.trackCount(count),
      ),
      onTap: onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          border: divider
              ? Border(bottom: BorderSide(color: c.hair, width: .5))
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: c.fg3),
              ),
            ),
            Text(
              NumberFormat.decimalPattern(
                context.l10n.intlLocale,
              ).format(count),
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: c.fg2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 18, color: c.fg3),
          ],
        ),
      ),
    );
  }
}
