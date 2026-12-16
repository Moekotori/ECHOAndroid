import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../l10n/localization.dart';
import '../../player/player_glyphs.dart';
import 'chat_tone.dart';

/// 顶栏状态行显示的三种状态。
enum ChatStatus { typing, listening, paused }

/// 顶栏：收起、歌手头像（封面）与名字、状态行，右侧收藏与更多。
class ChatHeader extends StatelessWidget {
  const ChatHeader({
    super.key,
    required this.tone,
    required this.cover,
    required this.name,
    required this.title,
    required this.status,
    required this.onClose,
    required this.onMore,
    this.favorite,
    this.onFavorite,
  });

  final ChatTone tone;
  final CoverArt cover;

  /// 歌手名，作为聊天对象。
  final String name;

  /// 曲名，用在「在听《…》」。
  final String title;
  final ValueListenable<ChatStatus> status;

  /// 是否已收藏；为 null 时这首歌不能收藏，不显示按钮。
  final bool? favorite;
  final VoidCallback? onFavorite;
  final VoidCallback onClose, onMore;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fav = favorite;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 8, 8),
      child: Row(
        children: [
          Pressable(
            onTap: onClose,
            scale: .85,
            semanticLabel: l10n.closePlayer,
            child: SizedBox.square(
              dimension: 40,
              child: Center(child: _Chevron(color: tone.ink)),
            ),
          ),
          SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: tone.shadow,
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: CoverImage(cover, radius: 20, border: false),
                  ),
                ),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: ValueListenableBuilder<ChatStatus>(
                    valueListenable: status,
                    builder: (context, s, _) => AnimatedScale(
                      scale: s == ChatStatus.paused ? 0 : 1,
                      duration: Motion.of(context, Motion.medium),
                      curve: s == ChatStatus.paused
                          ? Curves.easeInCubic
                          : Curves.easeOutBack,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: tone.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: tone.bgTop, width: 2.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.2,
                    color: tone.ink,
                    fontFamilyFallback: const ['EchoUiSC'],
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 16,
                  child: ValueListenableBuilder<ChatStatus>(
                    valueListenable: status,
                    builder: (context, s, _) {
                      final label = switch (s) {
                        ChatStatus.typing => l10n.chatTyping,
                        ChatStatus.listening => l10n.chatListening(title),
                        ChatStatus.paused => l10n.chatPaused,
                      };
                      return AnimatedSwitcher(
                        duration: Motion.of(context, Motion.medium),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, .5),
                              end: Offset.zero,
                            ).animate(a),
                            child: child,
                          ),
                        ),
                        child: Text(
                          label,
                          key: ValueKey(s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: s == ChatStatus.typing
                                ? tone.accent
                                : tone.ink.withValues(alpha: .45),
                            fontFamilyFallback: const ['EchoUiSC'],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (fav != null)
            Pressable(
              onTap: onFavorite,
              scale: .8,
              semanticLabel: fav ? l10n.unfavorite : l10n.favorite,
              child: SizedBox.square(
                dimension: 40,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.medium),
                    transitionBuilder: (child, a) => ScaleTransition(
                      scale: a.drive(
                        CurveTween(curve: Motion.springOf(context)),
                      ),
                      child: child,
                    ),
                    child: PlayerGlyph(
                      fav ? PlayerGlyphKind.heartFilled : PlayerGlyphKind.heart,
                      key: ValueKey(fav),
                      color: fav
                          ? tone.accent
                          : tone.ink.withValues(alpha: .72),
                      size: 22,
                    ),
                  ),
                ),
              ),
            ),
          Pressable(
            onTap: onMore,
            scale: .85,
            semanticLabel: l10n.moreActions,
            child: SizedBox.square(
              dimension: 40,
              child: Center(
                child: PlayerGlyph(
                  PlayerGlyphKind.more,
                  color: tone.ink.withValues(alpha: .72),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(24), painter: _ChevronPainter(color));
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) => canvas.drawPath(
    Path()
      ..moveTo(s.width * .25, s.height * .4)
      ..lineTo(s.width * .5, s.height * .62)
      ..lineTo(s.width * .75, s.height * .4),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color,
  );

  @override
  bool shouldRepaint(_ChevronPainter old) => old.color != color;
}
