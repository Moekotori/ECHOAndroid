import 'package:echo_link/echo_link.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/glass.dart';
import '../../design/pressable.dart';
import '../player/mini_player.dart';
import '../player/output_badge.dart';
import '../player/play_pause_ring.dart';
import '../player/spinning_disc.dart';
import 'remote_controller.dart';
import '../../l10n/localization.dart';

/// PC 曲目没有本机封面时按标题生成，同一首歌在各处颜色一致。
CoverArt pcCover(RemotePlayback now) =>
    CoverArt((now.title.hashCode ^ now.artist.hashCode) % 12);

/// 遥控模式下的迷你栏：显示电脑正在播放，播放键和左右滑动都发到电脑。
///
/// 和 [MiniPlayer] 同尺寸同外观，徽标换成电脑名，提示声音从哪里出来。
class RemoteMiniPlayer extends StatelessWidget {
  const RemoteMiniPlayer({
    super.key,
    required this.remote,
    required this.onOpen,
    this.onChooseControls,
    this.trailing,
  });
  final RemoteController remote;
  final VoidCallback onOpen;
  final VoidCallback? onChooseControls;
  final Widget? trailing;

  void _swipe(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < 300) return;
    HapticFeedback.lightImpact();
    remote.skip(v < 0 ? 1 : -1);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: remote,
    builder: (context, _) {
      final c = EchoColors.of(context);
      final now = remote.connectedPlayback;
      final device = now?.device ?? context.l10n.computer;
      return Pressable(
        scale: .98,
        onTap: onOpen,
        semanticLabel: context.l10n.openDeviceRemote(device),
        child: GlassSurface(
          radius: MiniPlayer.height / 2,
          child: SizedBox(
            height: MiniPlayer.height,
            child: Padding(
              padding: const EdgeInsets.only(left: 9, right: 8),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd: now == null ? null : _swipe,
                      child: Row(
                        children: [
                          if (now != null)
                            SpinningDisc(
                              cover: pcCover(now),
                              playing: now.playing,
                            )
                          else
                            SizedBox.square(
                              dimension: 46,
                              child: Icon(
                                Icons.desktop_windows_rounded,
                                color: c.fg2,
                              ),
                            ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  now?.title ??
                                      context.l10n.readingComputerPlayback,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -.15,
                                    color: now == null ? c.fg2 : c.fg,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        remote.errorLabel(context.l10n) ??
                                            now?.artist ??
                                            '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: c.fg2,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: OutputBadge(
                                        label: device,
                                        usb: false,
                                        icon: Icons.desktop_windows_rounded,
                                        onTap: onChooseControls,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PlayPauseRing(
                    playing: now?.playing ?? false,
                    progress: remote.progress,
                    color: c.tintInk(now == null ? 232 : pcCover(now).hue),
                    onToggle: remote.toggle,
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
