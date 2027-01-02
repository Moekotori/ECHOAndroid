import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';
import '../../design/spring_chime/companion.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_haptics.dart';
import '../../design/glass.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/single_pointer_guard.dart';
import '../connect/hub/cast_outputs.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import 'mini_lyrics.dart';
import 'mini_track_title.dart';
import 'output_badge.dart';
import 'player_controller.dart';
import 'play_pause_ring.dart';
import 'seek_scrub.dart';
import 'spinning_disc.dart';
import '../../l10n/localization.dart';

/// 悬浮迷你播放条：唱片、歌名与输出、进度环播放键、队列。底色混入封面色。
///
/// 左右滑动换曲：内容跟手并带阻尼，越过阈值或甩动时切歌，松手后回弹归位。
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({
    super.key,
    required this.onOpen,
    required this.onQueue,
    this.onChooseControls,
    this.onBrowse,
    this.cast,
    this.trailing,
    this.lyrics,
  });
  final VoidCallback onOpen;
  final VoidCallback? onQueue;
  final VoidCallback? onChooseControls, onBrowse;
  final CastOutputs? cast;

  /// 读取当前曲目歌词；给出时副标题在播放中显示当前句。
  final Future<List<LyricLine>> Function(Track)? lyrics;

  /// 放在队列键之后，由底部坞放入展开键。
  final Widget? trailing;

  static const height = 64.0;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with SingleTickerProviderStateMixin {
  late final _drag = AnimationController.unbounded(vsync: this);

  /// 上滑打开播放页：累计的上滑距离。
  double _lift = 0;
  // 手指松开后保持本次的预览，切歌回调不能把回弹中的标题推进两首。
  String? _dragPreview;

  /// 可左右滑动的那一段；宽度在拖动时现取，不为它另起一层布局回调。
  final _swipeArea = GlobalKey();

  /// 切换曲目、投送设备或系统收走触摸后，旧手势不能操作新的播放目标。
  Object? _swipeOrigin;

  Object _origin(PlayerController player) {
    final session = widget.cast?.active;
    return session == null
        ? seekIdentity(player)
        : (widget.cast, session.playbackKey);
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d, PlayerController player) {
    if (_swipeOrigin != _origin(player)) return;
    final width = _swipeArea.currentContext?.size?.width ?? 0;
    if (width <= 0) return;
    final delta = d.primaryDelta! / width;
    final towardNext = _drag.value + delta < 0;
    final session = widget.cast?.active;
    final allowed = towardNext
        ? session?.canNext ?? player.hasNext
        : session?.canPrevious ?? player.hasPrevious;
    _dragPreview = session == null && allowed
        ? player.previewTitle(forward: towardNext)
        : null;
    // 越拖越沉；无下一首/上一首时阻尼更重，提示到头了。
    final resistance = (1 - _drag.value.abs() * 1.6).clamp(.15, 1.0);
    _drag.value = (_drag.value + delta * resistance * (allowed ? 1 : .3)).clamp(
      -.5,
      .5,
    );
  }

  void _end(DragEndDetails d, PlayerController player) {
    if (_swipeOrigin != _origin(player)) {
      _settle();
      return;
    }
    final v = d.primaryVelocity ?? 0;
    final x = _drag.value;
    final forward = x < -.18 || v < -600;
    final back = x > .18 || v > 600;
    final cast = widget.cast;
    final session = cast?.active;
    if (cast != null && session != null) {
      if (forward && session.canNext || back && session.canPrevious) {
        EchoHaptics.trackSwipe(context);
        cast.skip(forward && session.canNext ? 1 : -1);
      }
    } else if (forward && player.hasNext) {
      EchoHaptics.trackSwipe(context);
      player.next();
    } else if (back && player.hasPrevious) {
      EchoHaptics.trackSwipe(context);
      player.previous();
    }
    _settle();
  }

  /// 回到原位；切歌手势被打断时也走这里，标题不会停在半透明的位置。
  void _settle() {
    if (!mounted) return;
    _drag.animateTo(
      0,
      duration: Motion.of(context, const Duration(milliseconds: 520)),
      curve: Motion.springOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    final cast = widget.cast;
    final session = cast?.active;
    final trackId = session?.trackId ?? track?.id;
    final title = session?.title ?? track?.title;
    final playing = session?.playing ?? player.playing;
    final cover = cast?.nowPlaying?.cover ?? track?.cover ?? const CoverArt(0);
    final c = EchoColors.of(context);
    final output = session == null
        ? OutputBadge.forPlayer(context, onTap: widget.onChooseControls)
        : null;

    final canOpen = track != null || session != null;
    return Pressable(
      scale: .98,
      onTap: canOpen ? widget.onOpen : widget.onBrowse,
      semanticLabel: canOpen
          ? context.l10n.openPlayer
          : context.l10n.selectTrackToPlay,
      // 往上一推就打开播放页，和点按一样。只认往上：往下拉留给外层折叠导航。
      child: SinglePointerGuard(
        onBegin: () => _swipeOrigin = _origin(player),
        onAbort: () => _swipeOrigin = null,
        child: RawGestureDetector(
          // 打开播放页已由点按提供给读屏，这里不再加滚动动作，免得把播放键并进同一个节点。
          excludeFromSemantics: true,
          gestures: {
            if (canOpen)
              UpwardDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    UpwardDragGestureRecognizer
                  >(UpwardDragGestureRecognizer.new, (r) {
                    r
                      // 和外层折叠导航用同一个触摸阈值，往上推时这里先接手。
                      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                        context,
                      )
                      ..onStart = (_) {
                        _lift = 0;
                      }
                      ..onUpdate = (d) {
                        _lift += d.delta.dy;
                      }
                      ..onEnd = (d) {
                        if (_swipeOrigin != _origin(player)) return;
                        if (_lift < -18 || (d.primaryVelocity ?? 0) < -300) {
                          EchoHaptics.selectionClick(context);
                          widget.onOpen();
                        }
                      };
                  }),
          },
          child: GlassSurface(
            radius: MiniPlayer.height / 2,
            child: SizedBox(
              height: MiniPlayer.height,
              child: Container(
                decoration: c.springChime
                    ? BoxDecoration(
                        image: DecorationImage(
                          image: AssetImage(
                            springAsset(c.isDark ? 'night-brocade' : 'brocade'),
                          ),
                          fit: BoxFit.fill,
                        ),
                      )
                    : null,
                padding: const EdgeInsets.only(left: 9, right: 8),
                child: track == null && session == null
                    ? Row(
                        children: [
                          if (c.springChime)
                            const SpringCompanion(
                              response: SpringResponse.wave,
                              child: SpringArt('asleep', width: 52, height: 44),
                            ),
                          Expanded(
                            child: Center(
                              child: Text(
                                player.errorLabel(context.l10n) ??
                                    context.l10n.selectTrackToPlay,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.fg2, fontSize: 14),
                              ),
                            ),
                          ),
                          if (output != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: output,
                            ),
                          ?widget.trailing,
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              key: _swipeArea,
                              behavior: HitTestBehavior.translucent,
                              dragStartBehavior: DragStartBehavior.down,
                              onHorizontalDragStart: (_) => _drag.value = 0,
                              onHorizontalDragUpdate: (d) => _update(d, player),
                              onHorizontalDragEnd: (d) => _end(d, player),
                              onHorizontalDragCancel: _settle,
                              child: AnimatedBuilder(
                                animation: _drag,
                                builder: (context, child) {
                                  final x = _drag.value;
                                  final preview = _dragPreview;
                                  if (x.abs() >= .035 &&
                                      session == null &&
                                      preview != null &&
                                      preview.isNotEmpty) {
                                    return _SwipePreview(
                                      title: preview,
                                      offset: x,
                                      child: child!,
                                    );
                                  }
                                  return Opacity(
                                    opacity: (1 - x.abs() * 1.3).clamp(
                                      0.0,
                                      1.0,
                                    ),
                                    child: FractionalTranslation(
                                      translation: Offset(x * .55, 0),
                                      child: child,
                                    ),
                                  );
                                },
                                child: Row(
                                  children: [
                                    SpinningDisc(
                                      cover: cover,
                                      playing: playing,
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: _titleSwitcher(
                                        context,
                                        ValueKey(trackId),
                                        _TitleBlock(
                                          key: ValueKey(trackId),
                                          playing: playing,
                                          title: title?.isNotEmpty == true
                                              ? title!
                                              : context.l10n.unknownTrack,
                                          output: output,
                                          // 本机播放、没出错也不在缓冲时才换成歌词。
                                          lyrics:
                                              session == null &&
                                                  track != null &&
                                                  player.errorLabel(
                                                        context.l10n,
                                                      ) ==
                                                      null &&
                                                  !player.buffering
                                              ? (track, widget.lyrics)
                                              : null,
                                          status: session != null
                                              ? session.renderer.name
                                              : player.errorLabel(
                                                      context.l10n,
                                                    ) ??
                                                    (player.buffering
                                                        ? context.l10n.buffering
                                                        : track?.artist ?? ''),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (c.springChime &&
                              MediaQuery.sizeOf(context).width >= 358)
                            SpringCompanion(
                              response: SpringResponse.wave,
                              child: SpringArt(
                                playing ? 'singing' : 'asleep',
                                width: 44,
                                height: 44,
                              ),
                            ),
                          // 只有进度环用封面色：换歌过渡的逐帧重建限制在这一小块，
                          // 整条播放条不跟着重建。
                          Builder(
                            builder: (context) => PlayPauseRing(
                              playing:
                                  playing ||
                                  session == null && player.buffering,
                              progress: () => session == null
                                  ? player.progress
                                  : session.durationMs > 0
                                  ? session.positionAt(DateTime.now()) /
                                        session.durationMs
                                  : 0,
                              color: c.tintInk(CoverTint.of(context)),
                              onToggle: session == null
                                  ? player.toggle
                                  : cast!.toggle,
                            ),
                          ),
                          if (widget.onQueue case final openQueue?) ...[
                            const SizedBox(width: 6),
                            EchoIconButton(
                              icon: Icons.playlist_play_rounded,
                              label: context.l10n.playQueue,
                              size: 44,
                              iconSize: 26,
                              color: c.fg2,
                              onTap: openQueue,
                            ),
                          ],
                          ?widget.trailing,
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 换歌时旧标题向上淡出、新标题从下方升起。每次构建传入新的 transitionBuilder，
/// 让 AnimatedSwitcher 重建离场项的过渡，从而区分进场与离场方向。
Widget _titleSwitcher(BuildContext context, Key current, Widget child) =>
    AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 460)),
      reverseDuration: Motion.of(context, const Duration(milliseconds: 260)),
      switchInCurve: Motion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (cur, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [
          for (final old in previous)
            IgnorePointer(child: ExcludeSemantics(child: old)),
          ?cur,
        ],
      ),
      transitionBuilder: (child, anim) {
        final incoming = child.key == current;
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: anim.drive(
              Tween(begin: Offset(0, incoming ? .45 : -.45), end: Offset.zero),
            ),
            child: child,
          ),
        );
      },
      child: child,
    );

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({
    super.key,
    required this.playing,
    required this.title,
    required this.output,
    required this.status,
    this.lyrics,
  });
  final String title, status;
  final bool playing;

  /// 当前曲目与歌词读取入口；读取入口为空时只显示 [status]。
  final (Track, Future<List<LyricLine>> Function(Track)?)? lyrics;
  final OutputBadge? output;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    if (lyrics case (final track, final load?)) {
      return MiniLyricLine(
        track: track,
        load: load,
        fallback: status,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: c.fg,
        ),
        layout: (lyric) => _layout(c, lyric),
      );
    }
    return _layout(c, null);
  }

  Widget _layout(EchoColors c, Widget? lyric) =>
      MediaQuery.withClampedTextScaling(
        maxScaleFactor: lyric == null ? 1.4 : 1.16,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Keep the output selector below the bar's central tap target even
            // when a short lyric replaces the track title in the folded dock.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 22),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child:
                    lyric ??
                    MiniTrackTitle(
                      title,
                      playing: playing,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -.15,
                        color: c.fg,
                      ),
                    ),
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Flexible(
                  child: lyric == null
                      ? Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.fg2),
                        )
                      : MiniTrackTitle(
                          title,
                          playing: playing,
                          style: TextStyle(fontSize: 12, color: c.fg2),
                        ),
                ),
                if (output case final badge?) ...[
                  const SizedBox(width: 6),
                  Flexible(child: badge),
                ],
              ],
            ),
          ],
        ),
      );
}

/// 只在往上拖过触摸阈值时接手的竖向拖动；往下的拖动不抢，留给外层。
class UpwardDragGestureRecognizer extends VerticalDragGestureRecognizer {
  UpwardDragGestureRecognizer({super.debugOwner});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved < -computeHitSlop(pointerDeviceKind, gestureSettings);
}

class _SwipePreview extends StatelessWidget {
  const _SwipePreview({
    required this.title,
    required this.offset,
    required this.child,
  });
  final String title;
  final double offset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final t = ((offset.abs() - .035) / .15).clamp(0.0, 1.0);
    final forward = offset < 0;
    final side = forward ? 1.0 : -1.0;
    return ClipRect(
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          FractionalTranslation(
            translation: Offset(-side * t, 0),
            child: child,
          ),
          FractionalTranslation(
            translation: Offset(side * (1 - t), 0),
            child: Row(
              children: [
                Icon(
                  forward
                      ? Icons.skip_next_rounded
                      : Icons.skip_previous_rounded,
                  color: c.fg2,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                      Text(
                        forward
                            ? context.l10n.nextTrack
                            : context.l10n.previousTrack,
                        maxLines: 1,
                        style: TextStyle(fontSize: 12, color: c.fg3),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
