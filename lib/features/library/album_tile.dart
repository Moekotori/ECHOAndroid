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
              fontWeight: FontWeight.w600,
              letterSpacing: -.1,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              FormatBadge(album.lead.quality),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  album.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: c.fg2),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hero(Widget child) =>
      heroTag == null ? child : Hero(tag: heroTag!, child: child);
}
