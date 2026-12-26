import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart' show LocalPcmDspState;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/page_activity.dart';
import '../../design/pressable.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../../preview/sample_catbot_signal.dart';
import '../lyrics/catbot/catbot_signal.dart';
import '../lyrics/hyperlane/hyperlane_backdrop.dart';
import '../lyrics/hyperlane/hyperlane_frame.dart';
import '../lyrics/hyperlane/hyperlane_look.dart';
import '../lyrics/hyperlane/hyperlane_stage.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_surface.dart';
import '../settings/output_info.dart';
import 'catbot_live_signal.dart';
import 'player_controller.dart';
import 'player_glyphs.dart';
import 'player_more_sheet.dart';
import 'player_options.dart';

/// 复用播放页的队列、进度、歌词列表和手势，仅在当前舞台可见时取频谱。
class HyperlanePlayer extends StatefulWidget {
  const HyperlanePlayer({
    super.key,
    required this.look,
    required this.clock,
    required this.loading,
    required this.options,
    required this.onClose,
    required this.onCast,
    required this.onSettings,
    required this.progress,
    required this.transport,
    required this.lyrics,
    this.onAddToPlaylist,
  });

  final HyperlaneLook look;
  final LyricsClock clock;
  final bool loading;
  final PlayerOptions options;
  final VoidCallback onClose, onCast, onSettings;
  final VoidCallback? onAddToPlaylist;
  final Widget Function(HyperlaneInk ink) progress, transport;
  final Widget Function(LyricsSurface surface) lyrics;

  @override
  State<HyperlanePlayer> createState() => _HyperlanePlayerState();
}

class _HyperlanePlayerState extends State<HyperlanePlayer>
    with VisualTicks, PageActivity, TrackFavorite, HyperlanePalette {
  late final LiveCatbotSignal _live = LiveCatbotSignal(
    fitSourceBands: true,
    maxAge: const Duration(milliseconds: 250),
    onFrame: () {
      if (mounted && _signal == _live) visualRate = _wanted;
    },
  );
  final _frame = HyperlaneFrame();
  SampleCatbotSignal? _sample;
  CatbotSignal? _signal;
  String? _track;
  Duration? _lastPosition;
  bool _calm = false, _lyrics = false;
  VisualRate? _wanted;
  int _elapsedMicros = 0;

  @override
  void initState() {
    super.initState();
    widget.options.addListener(_outputChanged);
  }

  @override
  void didUpdateWidget(HyperlanePlayer old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look) _lyrics = false;
    if (widget.options != old.options) {
      old.options.removeListener(_outputChanged);
      widget.options.addListener(_outputChanged);
    }
  }

  void _outputChanged() => setState(() {});

  @override
  void onPageActivityChanged(bool active) {
    if (!active) {
      _wanted = null;
      _live.listening = false;
      visualRate = null;
    }
    if (_track != null) setState(() {});
  }

  @override
  void dispose() {
    widget.options.removeListener(_outputChanged);
    _live.dispose();
    _frame.dispose();
    super.dispose();
  }

  bool _movedAcrossTrack(Duration position) {
    final last = _lastPosition;
    _lastPosition = position;
    return last != null &&
        (position - last).abs() > const Duration(milliseconds: 650);
  }

  void _syncSignal(PlayerController player) {
    final track = player.track;
    final native = player.isNative;
    final output = native ? OutputInfo.of(context) : null;
    final allowed =
        track != null &&
        widget.options.target.isLocal &&
        !Motion.reduced(context) &&
        (!native ||
            (!kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                !output!.direct &&
                output.dspState != LocalPcmDspState.unavailable));
    final visible =
        pageActive && (ModalRoute.isCurrentOf(context) ?? true) && !_lyrics;
    final moving = allowed && visible && player.playing;
    final position = player.position;
    // 播放中拖动或暂停时定位不保留上一段的峰值。
    final jumped = _movedAcrossTrack(position);
    if (_track != track?.id || jumped || (!allowed && _signal != null)) {
      _track = track?.id;
      _live.clear();
      _frame.reset();
    }
    if (!allowed) {
      _signal = null;
    } else if (native) {
      _signal = _live;
    } else {
      if (_sample?.duration != track.duration) {
        _sample = SampleCatbotSignal(duration: track.duration);
      }
      _signal = _sample;
    }
    _calm = MotionPreference.calmOf(context);
    _wanted = !moving
        ? null
        : _calm
        ? VisualRate.calm
        : VisualRate.display;
    _live.listening = moving && native;
    // 原生音频可能暂时没有 PCM。首帧到达再唤醒，失去采样后等峰值落完即停表。
    visualRate = native && !_live.hasFrame && _frame.resting ? null : _wanted;
    if (!moving || jumped) _elapsedMicros = 0;
  }

  @override
  void onVisualTick(Duration delta) {
    // 跟随 vsync，在高刷屏上合并过密的回调，避免把 10 Hz 原始帧绘制到 120 Hz。
    _elapsedMicros += delta == Duration.zero ? 16667 : delta.inMicroseconds;
    if (_elapsedMicros < 14000) return;
    final elapsed = _elapsedMicros;
    _elapsedMicros = 0;
    final position = widget.options.player.position;
    // 播放中拖动后，vsync 可能比页面的下一次 build 更早到达。
    if (_movedAcrossTrack(position)) {
      _live.clear();
      _frame.reset();
    }
    _frame.advance(_signal, position, elapsed / 1e6, calm: _calm);
    if (_frame.resting && _signal == _live) visualRate = null;
  }

  void _toggleLyrics() => setState(() => _lyrics = !_lyrics);

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    _syncSignal(player);
    if (track == null) return const SizedBox.shrink();
    final ink = inkFor(widget.look, track.cover);
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final position = player.isNative
        ? (player.nativeState.queueIndex ?? 0)
        : player.sampleQueueIndex;
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          _button(PlayerGlyphKind.close, l10n.closePlayer, widget.onClose),
          Expanded(
            child: Text(
              _lyrics
                  ? track.title
                  : track.album.isEmpty
                  ? l10n.nowPlaying
                  : track.album,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xdef6f7ff),
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
                letterSpacing: .18,
              ),
            ),
          ),
          if (favorite case final liked?)
            _button(
              liked ? PlayerGlyphKind.heartFilled : PlayerGlyphKind.heart,
              liked ? l10n.unfavorite : l10n.favorite,
              () => setFavorite(!liked),
              color: liked ? ink.pink : null,
              onLongPress: widget.onAddToPlaylist,
            ),
          _button(
            _lyrics ? PlayerGlyphKind.lyricsOn : PlayerGlyphKind.lyrics,
            _lyrics ? l10n.retroShowCover : l10n.lyrics,
            _toggleLyrics,
            color: _lyrics ? ink.surface.accent : null,
          ),
          _button(
            PlayerGlyphKind.more,
            l10n.moreActions,
            () => showPlayerMoreSheet(
              context,
              player: player,
              options: widget.options,
              onCast: widget.onCast,
              onSettings: widget.onSettings,
            ),
          ),
        ],
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: theme.copyWith(
          extensions: [...theme.extensions.values, _controls],
        ),
        child: Material(
          color: ink.shade,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _switchLook(
                HyperlaneBackdrop(
                  look: widget.look,
                  cover: track.cover,
                  frame: _frame,
                  ink: ink,
                ),
              ),
              AnimatedContainer(
                duration: Motion.of(context, const Duration(milliseconds: 260)),
                curve: Curves.easeOutCubic,
                color: ink.shade.withValues(alpha: _lyrics ? .62 : 0),
              ),
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide =
                        box.maxWidth >= 520 &&
                        box.maxWidth > box.maxHeight * 1.09;
                    final compact = wide && box.maxHeight < 530;
                    final pad = math.min(32.0, box.maxWidth * .07);
                    final progress = widget.progress(ink);
                    final transport = widget.transport(ink);
                    final stage = HyperlaneStage(
                      look: widget.look,
                      track: track,
                      clock: widget.clock,
                      loading: widget.loading,
                      ink: ink,
                      frame: _frame,
                      number: math.max(1, position + 1),
                      onLyrics: _toggleLyrics,
                      wide: wide,
                    );
                    return Column(
                      children: [
                        header,
                        Expanded(
                          child: _StageTransition(
                            showLyrics: _lyrics,
                            stage: _switchLook(stage),
                            lyrics: widget.lyrics(ink.surface),
                          ),
                        ),
                        Container(
                          constraints: BoxConstraints(
                            maxWidth: wide ? 920 : 560,
                          ),
                          padding: EdgeInsets.fromLTRB(
                            pad,
                            0,
                            pad,
                            compact ? 4 : 14,
                          ),
                          child: compact
                              ? Row(
                                  children: [
                                    Expanded(child: progress),
                                    const SizedBox(width: 20),
                                    Expanded(child: transport),
                                  ],
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    progress,
                                    SizedBox(
                                      height: box.maxHeight >= 690 ? 12 : 6,
                                    ),
                                    transport,
                                  ],
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchLook(Widget scene) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    transitionBuilder: (child, animation) =>
        FadeTransition(opacity: animation, child: child),
    layoutBuilder: (current, previous) => Stack(
      fit: StackFit.expand,
      children: [
        for (final layer in [?previous.lastOrNull, ?current])
          IgnorePointer(
            key: layer.key,
            ignoring: layer != current,
            child: ExcludeSemantics(
              excluding: layer != current,
              child: TickerMode(enabled: layer == current, child: layer),
            ),
          ),
      ],
    ),
    child: KeyedSubtree(key: ValueKey(widget.look), child: scene),
  );

  Widget _button(
    PlayerGlyphKind kind,
    String label,
    VoidCallback onTap, {
    Color? color,
    VoidCallback? onLongPress,
  }) => Pressable(
    onTap: onTap,
    onLongPress: onLongPress,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: 46,
      child: Center(child: PlayerGlyph(kind, color: color ?? Colors.white)),
    ),
  );

  static const _controls = EchoColors(
    brightness: Brightness.dark,
    bg: Color(0xff0a0d20),
    surface: Color(0xff161931),
    surfaceHigh: Color(0xff262948),
    fg: Color(0xfffcfbff),
    fg2: Color(0xdfeef0ff),
    fg3: Color(0xbfd7dbec),
    line: Color(0x24ffffff),
    hair: Color(0x38ffffff),
    glass: Color(0xa0181b32),
    glassLine: Color(0x35ffffff),
    dockShadow: Color(0x80000000),
  );
}

/// 展开歌词和返回共用同一进度，连点时从当前画面反向。过渡结束只挂载可见的一页。
class _StageTransition extends StatefulWidget {
  const _StageTransition({
    required this.showLyrics,
    required this.stage,
    required this.lyrics,
  });
  final bool showLyrics;
  final Widget stage, lyrics;

  @override
  State<_StageTransition> createState() => _StageTransitionState();
}

class _StageTransitionState extends State<_StageTransition>
    with SingleTickerProviderStateMixin {
  late final _reveal = AnimationController(
    vsync: this,
    value: widget.showLyrics ? 1 : 0,
  );

  @override
  void didUpdateWidget(_StageTransition old) {
    super.didUpdateWidget(old);
    if (old.showLyrics == widget.showLyrics) return;
    _reveal.duration = Motion.of(context, const Duration(milliseconds: 260));
    widget.showLyrics ? _reveal.forward() : _reveal.reverse();
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = ModalRoute.isCurrentOf(context) ?? true;
    Widget page(Widget child, bool shown) => IgnorePointer(
      ignoring: !shown,
      child: ExcludeSemantics(
        excluding: !shown,
        child: TickerMode(
          enabled: shown && active,
          child: RepaintBoundary(child: child),
        ),
      ),
    );
    final stage = page(widget.stage, !widget.showLyrics);
    final lyrics = page(widget.lyrics, widget.showLyrics);
    final distance = MotionPreference.calmOf(context) ? 4.0 : 14.0;
    return AnimatedBuilder(
      animation: _reveal,
      builder: (context, _) {
        final t = _reveal.value;
        // 错开歌词和曲目信息，避免两套文字在中间帧叠读。
        final exit = Curves.easeInOut.transform((t / .56).clamp(0.0, 1.0));
        final enter = Curves.easeInOut.transform(
          ((t - .44) / .56).clamp(0.0, 1.0),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (t < 1)
              Opacity(
                key: const ValueKey('stage'),
                opacity: 1 - exit,
                child: Transform.translate(
                  offset: Offset(0, -distance * exit),
                  child: stage,
                ),
              ),
            if (t > 0)
              Opacity(
                key: const ValueKey('lyrics'),
                opacity: enter,
                child: Transform.translate(
                  offset: Offset(0, distance * (1 - enter)),
                  child: lyrics,
                ),
              ),
          ],
        );
      },
    );
  }
}
