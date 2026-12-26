import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import 'format_badge.dart';
import 'track.dart';
import '../../l10n/localization.dart';

class AlbumTile extends StatelessWidget {
  const AlbumTile({
    super.key,
    required this.album,
    required this.onTap,
    this.onLongPress,
    this.heroTag,
  });
  // 正方形封面下有两行文字。横向货架和曲库网格共用高度，保留默认行距。
  static double captionHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    final title = (scale.scale(13.5) * 18 / 13.5).ceilToDouble();
    final artist = (scale.scale(12) * 16 / 12).ceilToDouble();
    return 18 + title + artist;
  }

  final Album album;
  final VoidCallback onTap;

  /// 长按：通常是 [showAlbumActions]。
  final VoidCallback? onLongPress;

  /// 打开专辑页时封面飞入的标记；同一页面内须唯一。
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: context.l10n.albumSemantics(album.title),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: _hero(
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 18,
                      spreadRadius: -8,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                child: CoverImage(album.lead.cover, radius: 14),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            album.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              height: 18 / 13.5,
              fontWeight: FontWeight.w600,
              letterSpacing: -.1,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 3),
          LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .55),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: FormatBadge(album.lead.quality),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    album.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 16 / 12,
                      color: c.fg2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _hero(Widget child) =>
      heroTag == null ? child : Hero(tag: heroTag!, child: child);
}
