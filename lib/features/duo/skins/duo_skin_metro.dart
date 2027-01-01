import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/cover_tint.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../library/track.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../player/metro_route.dart';
import '../../player/metro_route_view.dart';
import '../../player/player_controller.dart';

/// 「地铁线路」在上屏的无控件拼装：整幅只剩作者的线路图 [MetroRouteView]。
///
/// 顶栏（关闭/线路牌/收藏/设置）和控制台（投送/音质/队列/上一首/播放/下一首）
/// 都不拼，去掉右栏后线路图占满整屏。线路条、站点与站牌按作者原样保留——
/// 进度画面是用户点名保留的观赏内容，九个手势回调全传空函数，站点与列车
/// 只是看不见的热点，没有任何按钮外形。换歌的进站转场用 public 组件拼回。
class DuoMetroSkin extends StatefulWidget {
  const DuoMetroSkin({
    super.key,
    required this.track,
    required this.lines,
    required this.clock,
    required this.loading,
  });

  final Track track;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool loading;

  @override
  State<DuoMetroSkin> createState() => _DuoMetroSkinState();
}

class _DuoMetroSkinState extends State<DuoMetroSkin> with VisualTicks {
  MetroRouteSource? _route;
  PlayerController? _player;
  final _fraction = ValueNotifier(0.0);
  final _seconds = ValueNotifier((0, 0));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.of(context);
    if (!identical(player, _player)) {
      _route?.dispose();
      _route = MetroRouteSource(player);
      _player = player;
    }
    _syncTicker();
  }

  /// 播放时按曲长申请帧，列车和到站时间跟着走；暂停或没读到时长就停表。
  void _syncTicker() {
    final player = _player!;
    visualRate = player.playing && player.duration > Duration.zero
        ? VisualRate.forTrack(player.duration, player.speed)
        : null;
    _tick();
  }

  @override
  void onVisualTick(Duration delta) => _tick();

  /// 列车位置与到站时间照 metro_player.dart 从播放位置算；上屏没有拖动，
  /// 不需要拖动分支。
  void _tick() {
    final player = _player!;
    final total = player.duration.inMilliseconds;
    final ms = player.position.inMilliseconds.clamp(0, total);
    _fraction.value = total > 0 ? ms / total : 0;
    final next = (ms ~/ 1000, (total - ms) ~/ 1000);
    if (_seconds.value != next) _seconds.value = next;
  }

  @override
  void dispose() {
    _route?.dispose();
    _fraction.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = MetroTone.of(
      dark: EchoColors.of(context).isDark,
      hue: CoverTint.of(context),
    );
    return Material(
      color: tone.paper,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _route!,
          builder: (context, _) {
            final trip = _route!.trip;
            if (trip == null) return const SizedBox.shrink();
            // 换歌时像列车进站：旧的站牌向左淡出，新的从右边滑进来。
            return AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 560)),
              switchInCurve: Motion.emphasized,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) {
                final incoming =
                    child.key == ValueKey((trip.current.id, trip.number));
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween(
                      begin: Offset(incoming ? .12 : -.12, 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                );
              },
              child: MetroRouteView(
                key: ValueKey((trip.current.id, trip.number)),
                trip: trip,
                tone: tone,
                cover: widget.track.cover,
                album: widget.track.album,
                lines: widget.lines,
                clock: widget.clock,
                fraction: _fraction,
                seconds: _seconds,
                dragging: false,
                playing: _player!.playing,
                onPress: () {},
                onDragStart: () {},
                onDrag: (_) {},
                onDragEnd: () {},
                onDragCancel: () {},
                onSeekBy: (_) {},
                onTransfer: (_) {},
                onSwipe: (_) {},
                onLike: () {},
              ),
            );
          },
        ),
      ),
    );
  }
}
