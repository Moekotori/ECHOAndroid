import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/page_memory.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'player_sheet.dart';

void showPlayerGestures(BuildContext context) {
  final l = context.l10n;
  showPlayerSheet<void>(
    context,
    title: l.playerGestures,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (icon, text) in [
          (Icons.favorite_border_rounded, l.gestureFavorite),
          (Icons.swipe_left_rounded, l.gestureLyrics),
          (Icons.playlist_play_rounded, l.gestureQueue),
          (Icons.repeat_rounded, l.gestureModes),
        ])
          ListTile(leading: Icon(icon), title: Text(text)),
      ],
    ),
  );
}

/// 第一次进入封面页时使用底部工具行的空位，不遮住封面或音乐控件。
class PlayerGestureTip extends StatefulWidget {
  const PlayerGestureTip({super.key});

  @override
  State<PlayerGestureTip> createState() => _PlayerGestureTipState();
}

class _PlayerGestureTipState extends State<PlayerGestureTip> {
  static const _key = 'player/gestures-shown';
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    final memory = PageMemory.maybeOf(context);
    if (memory == null || memory.read<bool>(_key) == true) return;
    _show = true;
    memory.write(_key, true);
    _timer = Timer(const Duration(seconds: 7), _hide);
  }

  void _hide() {
    _timer?.cancel();
    if (mounted) setState(() => _show = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = EchoColors.of(context).fg2;
    final l = context.l10n;
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.medium),
      child: !_show
          ? const SizedBox.shrink()
          : Pressable(
              semanticLabel: l.playerGestures,
              onTap: () {
                _hide();
                showPlayerGestures(context);
              },
              child: SizedBox(
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.touch_app_outlined, size: 16, color: ink),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        l.gestureFavorite,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, height: 1.2, color: ink),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 16, color: ink),
                  ],
                ),
              ),
            ),
    );
  }
}
