import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import 'hold_scrub.dart';
import 'metro_route.dart';
import 'metro_route_view.dart';
import 'play_mode_sheet.dart';
import 'player_controller.dart';
import 'seek_scrub.dart';
import 'player_glyphs.dart';
import 'player_options.dart';
import 'queue_sheet.dart';
import 'signal_path_sheet.dart';

/// 选中「地铁线路」时的整页播放器：播放队列画成一条地铁线，每首歌是一站。
///
/// 本站是正在放的歌；列车按本曲进度从本站开往下一站，上下拖动列车跳到曲中位置；
/// 点前方或已过的站换乘到那首歌。播放方式就是线路类型（直达、环线、折返、随机、延长线），
/// 点顶部的线路牌切换。没有单独的歌词页，正在唱的一句显示在列车旁的车厢屏上。
class MetroPlayer extends StatefulWidget {
  const MetroPlayer({
    super.key,
    required this.lines,
    required this.clock,
    required this.options,
    required this.onClose,
    required this.onCast,
    required this.onSettings,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final PlayerOptions options;
  final VoidCallback onClose, onCast, onSettings;

  @override
  State<MetroPlayer> createState() => _MetroPlayerState();
}

class _MetroPlayerState extends State<MetroPlayer> with VisualTicks {
  MetroRouteSource? _route;
  PlayerController? _player;
  final _fraction = ValueNotifier(0.0);
  final _seconds = ValueNotifier((0, 0));

  /// 拖动列车定位；路线图按曲目换 key，切歌时旧的手势不会再回调，靠它作废。
  SeekScrub? _scrub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.of(context);
    if (!identical(player, _player)) {
      _scrub?.dispose();
      _scrub = SeekScrub(
        identity: () => seekIdentity(player),
        changes: player,
        onVoid: _settle,
      );
      _player = player;
      _route?.dispose();
      _route = MetroRouteSource(player);
    }
    _syncTicker();
  }

  void _syncTicker() {
    final player = _player!;
    final run =
        player.playing && player.duration > Duration.zero && !_scrub!.active;
    visualRate = run
        ? VisualRate.forTrack(player.duration, player.speed)
        : null;
    _tick();
  }

  @override
  void onVisualTick(Duration delta) => _tick();

  void _tick() {
    final player = _player!;
    final total = player.duration.inMilliseconds;
    final drag = _scrub!.fraction;
    final ms = drag == null
        ? player.position.inMilliseconds.clamp(0, total)
        : (total * drag).round();
    _fraction.value = drag ?? (total > 0 ? ms / total : 0);
    final next = (ms ~/ 1000, (total - ms) ~/ 1000);
    if (_seconds.value != next) _seconds.value = next;
  }

  void _dragStart() {
    if (_player!.duration <= Duration.zero || !_scrub!.check()) return;
    EchoHaptics.selectionClick(context);
    setState(() => _scrub!.start(_fraction.value));
    _syncTicker();
  }

  void _dragTo(double f) {
    if (_scrub!.move(f)) _tick();
  }

  void _dragEnd() {
    final scrub = _scrub!;
    final had = scrub.active;
    final d = scrub.end();
    if (d != null) {
      final player = _player!;
      EchoHaptics.lightImpact(context);
      // 拖到下一站也停在曲尾前一秒，免得松手就换歌。
      final end = player.duration > const Duration(seconds: 1)
          ? player.duration - const Duration(seconds: 1)
          : player.duration;
      final to = player.duration * d;
      player.seek(to > end ? end : to);
      widget.clock.sync();
    }
    if (had) _settle();
  }

  /// 手势被打断：列车回到实际位置，不跳转。
  void _dragCancel() {
    if (_scrub!.cancel()) _settle();
  }

  void _settle() {
    if (!mounted) return;
    setState(() {});
    _syncTicker();
  }

  void _seekBy(int seconds) {
    final player = _player!;
    final total = player.duration.inMilliseconds;
    if (total <= 0) return;
    final next = (player.position.inMilliseconds + seconds * 1000).clamp(
      0,
      total,
    );
    player.seek(Duration(milliseconds: next));
    widget.clock.sync();
    _tick();
  }

  /// 按住上一首、下一首快退快进时，暂停中列车也跟着走，歌词跟着校准。
  void _scrubbed() {
    widget.clock.sync();
    _tick();
  }

  Future<void> _transfer(MetroStation station) async {
    final ok = await _route!.transfer(station);
    if (!ok && mounted) showEchoToast(context, context.l10n.queueChanged);
  }

  @override
  void dispose() {
    _scrub?.dispose();
    _route?.dispose();
    _fraction.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    if (track == null) return const SizedBox.shrink();
    final app = EchoColors.of(context);
    final tone = MetroTone.of(dark: app.isDark, hue: CoverTint.of(context));
    final theme = Theme.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: tone.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // 音质标签、队列等沿用应用控件的地方读到站牌的配色。
      child: Theme(
        data: theme.copyWith(
          extensions: [...theme.extensions.values, _colors(app, tone)],
        ),
        child: Material(
          color: tone.paper,
          child: SafeArea(
            child: ListenableBuilder(
              listenable: _route!,
              builder: (context, _) {
                final trip = _route!.trip;
                if (trip == null) return const SizedBox.shrink();
                return LayoutBuilder(
                  builder: (context, box) {
                    final wide =
                        box.maxWidth > box.maxHeight && box.maxWidth >= 600;
                    final route = _routeView(trip, tone, track, player);
                    final console = _Console(
                      tone: tone,
                      player: player,
                      track: track,
                      options: widget.options,
                      onCast: widget.onCast,
                      onScrub: _scrubbed,
                    );
                    final header = [
                      _TopBar(
                        tone: tone,
                        trip: trip,
                        player: player,
                        track: track,
                        onClose: widget.onClose,
                        onSettings: widget.onSettings,
                      ),
                    ];
                    // 横屏：线路图占满左边整个高度，站牌和控件放在右边一栏。
                    if (wide) {
                      return Row(
                        children: [
                          Expanded(child: route),
                          SizedBox(
                            width: (box.maxWidth * .42).clamp(280.0, 380.0),
                            child: Column(
                              children: [...header, const Spacer(), console],
                            ),
                          ),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        ...header,
                        Expanded(child: route),
                        console,
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 换歌时像列车进站：旧的站牌向左淡出，新的从右边滑进来。
  Widget _routeView(
    MetroTrip trip,
    MetroTone tone,
    Track track,
    PlayerController player,
  ) => AnimatedSwitcher(
    duration: Motion.of(context, const Duration(milliseconds: 560)),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, anim) {
      final incoming = child.key == ValueKey((trip.current.id, trip.number));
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
      cover: track.cover,
      album: track.album,
      lines: widget.lines,
      clock: widget.clock,
      fraction: _fraction,
      seconds: _seconds,
      dragging: _scrub!.active,
      playing: player.playing,
      onPress: _scrub!.press,
      onDragStart: _dragStart,
      onDrag: _dragTo,
      onDragEnd: _dragEnd,
      onDragCancel: _dragCancel,
      onSeekBy: _seekBy,
      onTransfer: _transfer,
      onSwipe: (next) {
        if (player.track?.id != track.id ||
            !(next ? player.hasNext : player.hasPrevious)) {
          return;
        }
        EchoHaptics.trackSwipe(context);
        next ? player.next() : player.previous();
      },
      onLike: () => _like(player, track),
    ),
  );

  void _like(PlayerController player, Track track) {
    if (!_canFavorite(player, track) || !player.isNative) return;
    EchoHaptics.lightImpact(context);
    unawaited(_likeOnce(track.id));
  }

  Future<void> _likeOnce(String id) async {
    try {
      if (await const LocalCollections().isFavorite(id)) return;
    } on Exception {
      return;
    }
    if (mounted) await toggleDeviceFavorite(context, id);
  }

  static EchoColors _colors(EchoColors app, MetroTone t) => EchoColors(
    brightness: t.dark ? Brightness.dark : Brightness.light,
    bg: t.paper,
    surface: t.dark ? const Color(0xFF1C1A1C) : const Color(0xFFECE9E2),
    surfaceHigh: t.dark ? const Color(0xFF262326) : const Color(0xFFE4E0D8),
    fg: t.ink,
    fg2: t.ink2,
    fg3: t.ink3,
    line: t.ink.withValues(alpha: .12),
    hair: t.ink.withValues(alpha: .18),
    glass: t.paper.withValues(alpha: .93),
    glassLine: t.ink.withValues(alpha: .12),
    dockShadow: app.dockShadow,
    accent: t.line,
  );
}

bool _canFavorite(PlayerController player, Track track) =>
    !player.isRadio &&
    !player.isPodcast &&
    !track.id.startsWith('incoming:') &&
    player.nativeState.linkTrackId == null;

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tone,
    required this.trip,
    required this.player,
    required this.track,
    required this.onClose,
    required this.onSettings,
  });
  final MetroTone tone;
  final MetroTrip trip;
  final PlayerController player;
  final Track track;
  final VoidCallback onClose, onSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final canMode = !player.isRadio && !player.isPodcast;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            _Glyph(
              kind: PlayerGlyphKind.close,
              label: l10n.closePlayer,
              color: tone.ink,
              onTap: onClose,
            ),
            Expanded(
              child: Center(
                child: _LineBadge(
                  tone: tone,
                  label: _lineName(l10n, trip.line),
                  direction: _direction(l10n, trip),
                  onLongPress: canMode
                      ? () => showPlayModeSheet(context, player)
                      : null,
                  onTap: !canMode
                      ? null
                      : () {
                          EchoHaptics.selectionClick(context);
                          cyclePlayMode(context, player);
                        },
                ),
              ),
            ),
            if (_canFavorite(player, track))
              _Favorite(
                key: ValueKey(track.id),
                tone: tone,
                id: track.id,
                local: player.isNative,
                initial: track.favorite,
              )
            else
              const SizedBox(width: 44),
            _Glyph(
              kind: PlayerGlyphKind.more,
              label: l10n.playbackSettings,
              color: tone.ink,
              onTap: onSettings,
            ),
          ],
        ),
      ),
    );
  }
}

String _lineName(AppLocalizations l10n, MetroLine line) => switch (line) {
  MetroLine.direct => l10n.metroLineDirect,
  MetroLine.loop => l10n.metroLineLoop,
  MetroLine.shuttle => l10n.metroLineShuttle,
  MetroLine.shuffle => l10n.metroLineShuffle,
  MetroLine.extension => l10n.metroLineExtension,
};

/// 线路牌：线路色圆环和线路名，下面一行小字写开往哪一站、共几站。点它换播放方式。
class _LineBadge extends StatelessWidget {
  const _LineBadge({
    required this.tone,
    required this.label,
    required this.direction,
    this.onLongPress,
    this.onTap,
  });
  final MetroTone tone;
  final String label, direction;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .94,
    semanticLabel: '$label, $direction',
    onLongPress: onLongPress,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.fast),
        child: Column(
          key: ValueKey((label, direction)),
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: tone.line, width: 4),
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: tone.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                direction,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, height: 1.25, color: tone.ink3),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 开往哪一站和还有几站，写在线路牌下面。
String _direction(AppLocalizations l10n, MetroTrip trip) {
  final last = trip.terminus ?? trip.ahead.lastOrNull;
  final text = switch (trip.line) {
    MetroLine.shuffle => l10n.metroSurpriseNext,
    MetroLine.shuttle => l10n.metroBoundFor(trip.current.title),
    MetroLine.loop => l10n.metroBoundFor(
      trip.next?.title ?? trip.current.title,
    ),
    MetroLine.direct || MetroLine.extension =>
      last == null ? l10n.metroEndOfLine : l10n.metroBoundFor(last.title),
  };
  final stops = switch (trip.line) {
    MetroLine.direct || MetroLine.extension =>
      trip.total > trip.number
          ? l10n.metroStops(trip.total - trip.number)
          : null,
    MetroLine.loop => l10n.metroStops(trip.total),
    MetroLine.shuttle || MetroLine.shuffle => null,
  };
  return stops == null ? text : '$text · $stops';
}

/// 底部：投送、音质、队列一行，下面是上一首、播放/暂停、下一首。
class _Console extends StatelessWidget {
  const _Console({
    required this.tone,
    required this.player,
    required this.track,
    required this.options,
    required this.onCast,
    required this.onScrub,
  });
  final MetroTone tone;
  final PlayerController player;
  final Track track;
  final PlayerOptions options;
  final VoidCallback onCast, onScrub;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final playing = player.playing || player.buffering;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _Glyph(
                kind: options.target.isLocal
                    ? PlayerGlyphKind.cast
                    : PlayerGlyphKind.casting,
                label: l10n.castToOtherDevices,
                color: tone.ink2,
                onTap: onCast,
              ),
              Expanded(
                child: Center(
                  child: ListenableBuilder(
                    listenable: options,
                    builder: (context, _) => SignalTag(
                      options: options,
                      track: track,
                      onTap: () => showSignalPath(context, options),
                    ),
                  ),
                ),
              ),
              _Glyph(
                kind: PlayerGlyphKind.queue,
                label: l10n.playQueue,
                color: tone.ink2,
                onTap: () => showQueue(context, player),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HoldScrub(
                player: player,
                forward: false,
                onSeek: onScrub,
                child: _Glyph(
                  kind: PlayerGlyphKind.previous,
                  label: l10n.previousTrack,
                  color: tone.ink,
                  box: 64,
                  glyph: PlayerGlyphSize.skip,
                  onTap: player.previous,
                ),
              ),
              const SizedBox(width: 28),
              Pressable(
                scale: .88,
                semanticLabel: playing ? l10n.pause : l10n.play,
                onTap: () {
                  EchoHaptics.lightImpact(context);
                  player.toggle();
                },
                child: SizedBox.square(
                  dimension: 76,
                  child: Center(
                    child: PlayPauseGlyph(
                      playing: playing,
                      color: tone.ink,
                      size: PlayerGlyphSize.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 28),
              HoldScrub(
                player: player,
                forward: true,
                onSeek: onScrub,
                child: _Glyph(
                  kind: PlayerGlyphKind.next,
                  label: l10n.nextTrack,
                  color: tone.ink,
                  box: 64,
                  glyph: PlayerGlyphSize.skip,
                  onTap: player.next,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Glyph extends StatelessWidget {
  const _Glyph({
    required this.kind,
    required this.label,
    required this.color,
    required this.onTap,
    this.box = 44,
    this.glyph = PlayerGlyphSize.secondary,
  });
  final PlayerGlyphKind kind;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final double box, glyph;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .84,
    semanticLabel: label,
    onTap: onTap,
    child: SizedBox.square(
      dimension: box,
      child: Center(
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.fast),
          child: PlayerGlyph(
            kind,
            key: ValueKey(kind),
            color: color,
            size: glyph,
          ),
        ),
      ),
    ),
  );
}

/// 收藏：本机曲目读写曲库；样例播放只在页面上切换。
class _Favorite extends StatefulWidget {
  const _Favorite({
    super.key,
    required this.tone,
    required this.id,
    required this.local,
    required this.initial,
  });
  final MetroTone tone;
  final String id;
  final bool local, initial;

  @override
  State<_Favorite> createState() => _FavoriteState();
}

class _FavoriteState extends State<_Favorite> {
  late bool _on = widget.initial;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.local) {
      localCollectionChanges.addListener(_read);
      _read();
    }
  }

  Future<void> _read() async {
    try {
      final value = await const LocalCollections().isFavorite(widget.id);
      if (mounted && !_saving) setState(() => _on = value);
    } on Exception {
      // 曲库暂时读不到时保留当前显示。
    }
  }

  Future<void> _toggle() async {
    if (_saving) return;
    EchoHaptics.lightImpact(context);
    if (!widget.local) {
      setState(() => _on = !_on);
      return;
    }
    _saving = true;
    final saved = await toggleDeviceFavorite(context, widget.id);
    _saving = false;
    if (mounted && saved != null) setState(() => _on = saved);
  }

  @override
  void dispose() {
    localCollectionChanges.removeListener(_read);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Glyph(
    kind: _on ? PlayerGlyphKind.heartFilled : PlayerGlyphKind.heart,
    label: _on ? context.l10n.unfavorite : context.l10n.favorite,
    color: _on ? widget.tone.line : widget.tone.ink,
    onTap: _toggle,
  );
}
