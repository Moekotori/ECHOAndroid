import 'dart:async';

import 'package:echo_platform/echo_platform.dart' show LocalCollections;
import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/spring_chime/art.dart';
import '../design/spring_chime/companion.dart';
import '../design/cover_art.dart';
import '../design/cover_tint.dart';
import '../design/echo_haptics.dart';
import '../design/motion.dart';
import '../design/single_pointer_guard.dart';
import '../design/visual_ticks.dart';
import '../design/pressable.dart';
import '../features/library/device_playlist_actions.dart';
import '../features/library/track.dart';
import '../features/lyrics/lyric_line.dart';
import '../features/player/mini_lyrics.dart';
import '../features/player/mini_track_title.dart';
import '../features/player/output_badge.dart';
import '../features/player/player_controller.dart';
import '../features/player/player_glyphs.dart';
import '../features/player/player_options.dart';
import '../features/player/seek_scrub.dart';
import '../features/player/signal_path_sheet.dart';
import '../l10n/localization.dart';

/// 平板横屏底部播放栏的底：侧栏同色，左侧从封面色淡淡晕开，顶边一道细线和向上的浅影。
class TabletBarSurface extends StatelessWidget {
  const TabletBarSurface({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final wash = c.tintInk(CoverTint.of(context));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        image: c.springChime
            ? DecorationImage(
                image: AssetImage(
                  springAsset(c.isDark ? 'night-brocade' : 'brocade'),
                ),
                fit: BoxFit.fill,
              )
            : null,
        border: Border(top: BorderSide(color: c.line)),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, c.isDark ? .28 : .07),
            blurRadius: 14,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              wash.withValues(alpha: c.isDark ? .16 : .09),
              wash.withValues(alpha: 0),
            ],
            stops: const [0, .5],
          ),
        ),
        child: child,
      ),
    );
  }
}

/// 平板横屏底部的播放栏，照 PC 端经典栏分三段：
/// 左边封面、曲名、艺人与专辑、信号标签；中间收藏、上一首、播放、下一首、
/// 播放方式和进度；右边当前歌词与队列。
class TabletPlayerBar extends StatelessWidget {
  const TabletPlayerBar({
    super.key,
    required this.options,
    required this.onOpen,
    required this.onQueue,
    this.onChooseControls,
    this.onBrowse,
    this.lyrics,
  });

  final PlayerOptions options;
  final VoidCallback onOpen;
  final VoidCallback? onQueue;
  final VoidCallback? onChooseControls, onBrowse;
  final Future<List<LyricLine>> Function(Track)? lyrics;

  /// 不含底部系统栏的高度。
  static const height = 124.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const pad = 12.0;
      final width = box.maxWidth - pad * 2;
      final gap = width < 900 ? 12.0 : 24.0;
      // 窄横屏给标题和信号标签留出宽度，五个播放键至少需要 268。
      final center = (width * .44).clamp(280.0, 600.0);
      final side = ((width - center) / 2 - gap).clamp(0.0, double.infinity);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: pad),
        child: Row(
          children: [
            SizedBox(
              width: side,
              child: _Identity(
                options: options,
                onOpen: onOpen,
                onBrowse: onBrowse,
              ),
            ),
            SizedBox(width: gap),
            SizedBox(width: center, child: const _Transport()),
            SizedBox(width: gap),
            SizedBox(
              width: side,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Builder(
                    builder: (context) {
                      final output = OutputBadge.forPlayer(
                        context,
                        onTap: onChooseControls,
                        deviceIcon: Icons.tablet_android_rounded,
                      );
                      if (output == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(right: 8, bottom: 6),
                        child: output,
                      );
                    },
                  ),
                  _Aside(onQueue: onQueue, onLyrics: onOpen, lyrics: lyrics),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// 新内容从下方轻轻升起，旧内容同时淡出。
Widget _rise(BuildContext context, Object key, Widget child) =>
    AnimatedSwitcher(
      duration: Motion.of(context, Motion.medium),
      switchInCurve: Motion.emphasized,
      switchOutCurve: Motion.exit,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .12),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(key), child: child),
    );

class _Identity extends StatefulWidget {
  const _Identity({required this.options, required this.onOpen, this.onBrowse});
  final PlayerOptions options;
  final VoidCallback onOpen;
  final VoidCallback? onBrowse;

  @override
  State<_Identity> createState() => _IdentityState();
}

class _IdentityState extends State<_Identity> {
  double _dx = 0;
  Object? _swipeOrigin;

  /// 左右甩动换曲，和迷你播放条一样。
  void _swipe(PlayerController player, double velocity) {
    if (_swipeOrigin != seekIdentity(player)) return;
    final forward = _dx < -40 || velocity < -500;
    final back = _dx > 40 || velocity > 500;
    _dx = 0;
    if (forward && player.hasNext) {
      EchoHaptics.trackSwipe(context);
      player.next();
    } else if (back && player.hasPrevious) {
      EchoHaptics.trackSwipe(context);
      player.previous();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final track = player.track;
    if (track == null) {
      return Pressable(
        onTap: widget.onBrowse,
        semanticLabel: context.l10n.selectTrackToPlay,
        child: Row(
          children: [
            const _EmptyCover(),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                player.errorLabel(context.l10n) ??
                    context.l10n.selectTrackToPlay,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: c.fg3),
              ),
            ),
          ],
        ),
      );
    }
    final title = track.title.isEmpty ? context.l10n.unknownTrack : track.title;
    final subtitle = [
      track.artist,
      track.album,
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    return SinglePointerGuard(
      onBegin: () => _swipeOrigin = seekIdentity(player),
      onAbort: () => _swipeOrigin = null,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _dx = 0,
        onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
        onHorizontalDragEnd: (d) => _swipe(player, d.primaryVelocity ?? 0),
        child: Row(
          children: [
            Pressable(
              scale: .96,
              onTap: widget.onOpen,
              semanticLabel: context.l10n.openPlayer,
              child: _Cover(track: track),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: _rise(
                context,
                track.id,
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: widget.onOpen,
                      child: MiniTrackTitle(
                        title,
                        playing: player.playing,
                        style: TextStyle(
                          fontSize: 19,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.25,
                          color: c.fg,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, height: 1.2, color: c.fg2),
                    ),
                    if (!player.isRadio && !player.isPodcast) ...[
                      const SizedBox(height: 10),
                      DefaultTextStyle.merge(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: SignalTag(
                          options: widget.options,
                          track: track,
                          onTap: () => showSignalPath(context, widget.options),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.track});
  final Track track;

  static const size = 104.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, c.isDark ? .45 : .2),
            blurRadius: 18,
            spreadRadius: -5,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SizedBox.square(
        dimension: size,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          switchInCurve: Motion.emphasized,
          child: CoverImage(track.cover, key: ValueKey(track.id), radius: 11),
        ),
      ),
    );
  }
}

class _EmptyCover extends StatelessWidget {
  const _EmptyCover();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      width: _Cover.size,
      height: _Cover.size,
      decoration: BoxDecoration(
        color: c.fg.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(Icons.music_note_rounded, size: 32, color: c.fg3),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final track = player.track;
    final ready = track != null;
    final l10n = context.l10n;
    final mode = player.playMode;
    final accent = c.tintInk(CoverTint.of(context));
    final canFavorite =
        track != null &&
        !player.isRadio &&
        !player.isPodcast &&
        !track.id.startsWith('incoming:') &&
        player.nativeState.linkTrackId == null;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 40,
                child: canFavorite
                    ? _Favorite(
                        key: ValueKey(track.id),
                        track: track,
                        localId: player.isNative ? track.id : null,
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              _Glyph(
                kind: PlayerGlyphKind.previous,
                label: l10n.previousTrack,
                size: 24,
                color: c.fg,
                onTap: ready && player.hasPrevious ? player.previous : null,
              ),
              const SizedBox(width: 14),
              _Glyph(
                kind: player.playing
                    ? PlayerGlyphKind.pause
                    : PlayerGlyphKind.play,
                label: player.playing ? l10n.pause : l10n.play,
                size: 42,
                box: 52,
                color: c.fg,
                onTap: ready
                    ? () {
                        EchoHaptics.selectionClick(context);
                        player.toggle();
                      }
                    : null,
              ),
              const SizedBox(width: 14),
              _Glyph(
                kind: PlayerGlyphKind.next,
                label: l10n.nextTrack,
                size: 24,
                color: c.fg,
                onTap: ready && player.hasNext ? player.next : null,
              ),
              const SizedBox(width: 14),
              // 非顺序播放时下方点一个强调色小点，和 PC 端一致。
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  _Glyph(
                    kind: switch (mode) {
                      PlayMode.sequential => PlayerGlyphKind.sequential,
                      PlayMode.shuffle => PlayerGlyphKind.shuffle,
                      PlayMode.loopOne => PlayerGlyphKind.repeatOne,
                      PlayMode.loopAll => PlayerGlyphKind.repeat,
                      PlayMode.smartRadio => PlayerGlyphKind.smartRadio,
                    },
                    label: l10n.playModeSemantics(mode.localizedLabel(l10n)),
                    size: 21,
                    color: mode == PlayMode.sequential ? c.fg2 : c.fg,
                    onTap: ready
                        ? () => player.playMode = player.nextPlayMode
                        : null,
                  ),
                  if (mode != PlayMode.sequential)
                    Positioned(
                      bottom: 3,
                      child: IgnorePointer(
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        // 行高固定，换字体或放大字号时不撑高播放栏。
        SizedBox(
          height: 20,
          child: _BarProgress(player: player, fill: accent),
        ),
        const SizedBox(height: 2),
      ],
    );
  }
}

/// 收藏键：本机曲目读写 Room 收藏，样例和其他来源只切换本地状态。
class _Favorite extends StatefulWidget {
  const _Favorite({super.key, required this.track, required this.localId});

  final Track track;
  final String? localId;

  @override
  State<_Favorite> createState() => _FavoriteState();
}

class _FavoriteState extends State<_Favorite> {
  late bool _on = widget.track.favorite;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.localId != null) {
      localCollectionChanges.addListener(_read);
      unawaited(_read());
    }
  }

  @override
  void dispose() {
    if (widget.localId != null) localCollectionChanges.removeListener(_read);
    super.dispose();
  }

  Future<void> _read() async {
    final id = widget.localId;
    if (id == null) return;
    try {
      final value = await const LocalCollections().isFavorite(id);
      if (mounted && !_saving) setState(() => _on = value);
    } on Exception {
      // Room 暂时读不到时沿用曲目自带的值。
    }
  }

  Future<void> _toggle() async {
    if (_saving) return;
    EchoHaptics.lightImpact(context);
    final id = widget.localId;
    if (id == null) {
      setState(() => _on = !_on);
      return;
    }
    _saving = true;
    final saved = await toggleDeviceFavorite(context, id);
    _saving = false;
    if (mounted && saved != null) setState(() => _on = saved);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return _Glyph(
      kind: _on ? PlayerGlyphKind.heartFilled : PlayerGlyphKind.heart,
      label: context.l10n.favorite,
      size: 21,
      color: _on ? c.liked : c.fg2,
      onTap: _toggle,
    );
  }
}

/// 右段：当前歌词（点按打开歌词页）、队列。
class _Aside extends StatelessWidget {
  const _Aside({
    required this.onQueue,
    required this.onLyrics,
    required this.lyrics,
  });
  final VoidCallback? onQueue;
  final VoidCallback onLyrics;
  final Future<List<LyricLine>> Function(Track)? lyrics;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final track = player.track;
    final load = lyrics;
    final showLyric =
        track != null &&
        load != null &&
        player.errorLabel(context.l10n) == null;
    return Row(
      children: [
        if (c.springChime && MediaQuery.sizeOf(context).width >= 1000)
          SpringCompanion(
            response: SpringResponse.wave,
            child: SpringArt(
              player.playing ? 'singing' : 'asleep',
              width: 64,
              height: 50,
            ),
          ),
        Expanded(
          child: showLyric
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onLyrics,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: MiniLyricLine(
                      track: track,
                      load: load,
                      fallback: '',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: c.fg2,
                      ),
                    ),
                  ),
                )
              : const SizedBox(),
        ),
        const SizedBox(width: 10),
        _Glyph(
          kind: PlayerGlyphKind.lyrics,
          label: context.l10n.lyrics,
          size: 21,
          color: c.fg2,
          onTap: track == null ? null : onLyrics,
        ),
        const SizedBox(width: 4),
        _Glyph(
          kind: PlayerGlyphKind.queue,
          label: context.l10n.playQueue,
          size: 22,
          color: c.fg2,
          onTap: onQueue,
        ),
      ],
    );
  }
}

class _Glyph extends StatelessWidget {
  const _Glyph({
    required this.kind,
    required this.label,
    required this.size,
    required this.color,
    required this.onTap,
    this.box = 40,
  });

  final PlayerGlyphKind kind;
  final String label;
  final double size, box;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    onTap: onTap,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: box,
      child: Center(
        child: AnimatedOpacity(
          opacity: onTap == null ? .32 : 1,
          duration: Motion.of(context, Motion.fast),
          child: PlayerGlyph(kind, color: color, size: size),
        ),
      ),
    ),
  );
}

/// 栏内进度：时间夹着一条细线，按住变粗，拖动或点按跳转。
/// 进度按歌曲时长从播放器的时间锚点采样，拖动时跟手，暂停时停表。
class _BarProgress extends StatefulWidget {
  const _BarProgress({required this.player, required this.fill});
  final PlayerController player;
  final Color fill;

  @override
  State<_BarProgress> createState() => _BarProgressState();
}

class _BarProgressState extends State<_BarProgress> with VisualTicks {
  final _fraction = ValueNotifier(0.0);
  final _seconds = ValueNotifier((0, 0));
  late SeekScrub _scrub = _newScrub();

  SeekScrub _newScrub() => SeekScrub(
    identity: () => seekIdentity(widget.player),
    changes: widget.player,
    onVoid: _settle,
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_BarProgress old) {
    super.didUpdateWidget(old);
    if (!identical(old.player, widget.player)) {
      _scrub.dispose();
      _scrub = _newScrub();
    }
    _sync();
  }

  void _sync() {
    final ticking =
        widget.player.playing &&
        widget.player.duration > Duration.zero &&
        !_scrub.active;
    visualRate = ticking
        ? VisualRate.forTrack(widget.player.duration, widget.player.speed)
        : null;
    _update();
  }

  @override
  void onVisualTick(Duration delta) => _update();

  void _update() {
    final player = widget.player;
    final total = player.duration.inMilliseconds;
    final drag = _scrub.fraction;
    final ms = drag == null
        ? player.position.inMilliseconds.clamp(0, total)
        : (total * drag).round();
    _fraction.value = drag ?? (total > 0 ? ms / total : 0);
    final next = (ms ~/ 1000, total ~/ 1000);
    if (_seconds.value != next) _seconds.value = next;
  }

  double _at(Offset local, double width) => (local.dx / width).clamp(0.0, 1.0);

  void _begin(Offset local, double width) {
    if (width <= 0 || widget.player.duration <= Duration.zero) return;
    setState(() => _scrub.start(_at(local, width)));
    _sync();
  }

  void _move(Offset local, double width) {
    if (width > 0 && _scrub.move(_at(local, width))) _update();
  }

  /// 松手才跳转一次；途中切歌或时长变化时这次拖动已作废，不跳。
  void _commit() {
    final had = _scrub.active;
    final fraction = _scrub.end();
    if (fraction != null) {
      EchoHaptics.selectionClick(context);
      widget.player.seek(widget.player.duration * fraction);
    }
    if (had) _settle();
  }

  void _cancel() {
    if (_scrub.cancel()) _settle();
  }

  void _settle() {
    if (!mounted) return;
    setState(() {});
    _sync();
  }

  @override
  void dispose() {
    _scrub.dispose();
    _fraction.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final engaged = _scrub.active;
    final time = TextStyle(
      fontSize: 11.5,
      height: 1,
      fontWeight: FontWeight.w500,
      color: engaged ? c.fg : c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget clock(int Function((int, int)) pick, TextAlign align) =>
        ValueListenableBuilder(
          valueListenable: _seconds,
          builder: (context, s, _) => SizedBox(
            width: 44,
            child: Text(
              formatDuration(Duration(seconds: pick(s))),
              textAlign: align,
              maxLines: 1,
              overflow: TextOverflow.visible,
              style: time,
            ),
          ),
        );
    return Row(
      children: [
        clock((s) => s.$1, TextAlign.right),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            slider: true,
            label: context.l10n.playbackProgressControl,
            child: LayoutBuilder(
              builder: (context, box) => SinglePointerGuard(
                onBegin: _scrub.press,
                onFinish: _scrub.release,
                onAbort: _cancel,
                child: GestureDetector(
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) =>
                      _begin(d.localPosition, box.maxWidth),
                  onHorizontalDragUpdate: (d) =>
                      _move(d.localPosition, box.maxWidth),
                  onHorizontalDragEnd: (_) => _commit(),
                  onHorizontalDragCancel: _scrub.cancelPreview,
                  onTapDown: (d) => _begin(d.localPosition, box.maxWidth),
                  onTapUp: (_) => _commit(),
                  onTapCancel: _scrub.cancelPreview,
                  child: Center(
                    child: AnimatedContainer(
                      duration: Motion.of(context, Motion.fast),
                      curve: Motion.emphasized,
                      height: engaged ? 8 : 4,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: Size(box.maxWidth, engaged ? 8 : 4),
                          painter: _LinePainter(
                            fraction: _fraction,
                            fill: widget.fill,
                            rail: c.fg.withValues(alpha: c.isDark ? .14 : .1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        clock((s) => s.$2, TextAlign.left),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({required this.fraction, required this.fill, required this.rail})
    : super(repaint: fraction);

  final ValueNotifier<double> fraction;
  final Color fill, rail;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, r),
      Paint()..color = rail,
    );
    final w = size.width * fraction.value.clamp(0.0, 1.0);
    if (w <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, size.height), r),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.fill != fill || old.rail != rail || old.fraction != fraction;
}
