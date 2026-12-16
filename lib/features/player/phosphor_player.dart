import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/catbot/catbot_signal.dart';
import '../lyrics/phosphor/phosphor_cover.dart';
import '../lyrics/phosphor/phosphor_crt.dart';
import '../lyrics/phosphor/phosphor_spectrum.dart';
import '../lyrics/phosphor/phosphor_tail.dart';
import '../lyrics/phosphor/phosphor_tone.dart';
import '../lyrics/terminal/terminal_tone.dart';
import '../../preview/sample_catbot_signal.dart';
import '../settings/settings_controller.dart';
import 'catbot_live_signal.dart';
import 'phosphor_controls.dart';
import 'play_mode_sheet.dart';
import 'player_controller.dart';
import 'player_glyphs.dart';
import 'player_options.dart';
import 'queue_sheet.dart';
import 'signal_path.dart';
import 'signal_path_sheet.dart';

/// 选中「终端」时的整页播放器：一台绿色荧光屏终端，封面与歌词合在一页。
///
/// 从上到下是两条命令和它们的输出：`$ now-playing` 打印曲目（封面转成荧光绿，
/// 按住看原色），`$ tail -f lyrics.lrc` 把歌词一行行追加到屏幕底部，占满中间
/// 所有空间。底部是方块进度条（点按或拖动跳转）、htop 式功能键和状态行。
/// 暂停时整页静止。
class PhosphorPlayer extends StatefulWidget {
  const PhosphorPlayer({
    super.key,
    required this.lines,
    required this.clock,
    required this.lyricsLoading,
    required this.options,
    required this.onClose,
    required this.onCast,
    required this.onSettings,
    this.onAddToPlaylist,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool lyricsLoading;
  final PlayerOptions options;
  final VoidCallback onClose, onCast, onSettings;
  final VoidCallback? onAddToPlaylist;

  @override
  State<PhosphorPlayer> createState() => _PhosphorPlayerState();
}

class _PhosphorPlayerState extends State<PhosphorPlayer>
    with SingleTickerProviderStateMixin {
  /// 动效时钟（秒）：只在播放时逐帧走。
  final _frame = ValueNotifier(0.0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  PlayerController? _player;

  /// 频谱：本机原生播放读真实 FFT（只在本机输出、播放中、页面可见且前台时订阅），
  /// 样例模式用样例频谱。
  final _live = LiveCatbotSignal();
  SampleCatbotSignal? _sample;
  late final AppLifecycleListener _lifecycle;
  var _foreground = true;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) =>
          setState(() => _foreground = state == AppLifecycleState.resumed),
    );
  }

  CatbotSignal _signal(PlayerController player, Track track) {
    if (player.isNative) {
      _live.listening =
          widget.options.target.isLocal &&
          player.playing &&
          _foreground &&
          (ModalRoute.isCurrentOf(context) ?? true);
      return _live;
    }
    final sample = _sample;
    if (sample != null && sample.duration == track.duration) return sample;
    return _sample = SampleCatbotSignal(duration: track.duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _player = PlayerScope.of(context);
    _syncTicker();
  }

  void _syncTicker() {
    final run = _player!.playing && !Motion.reduced(context);
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    _frame.value += (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    _lifecycle.dispose();
    _live.dispose();
    super.dispose();
  }

  void _seek(Duration at) {
    _player!.seek(at);
    widget.clock.sync();
  }

  bool _canFavorite(PlayerController p, Track t) =>
      p.isNative &&
      !p.isRadio &&
      !p.isPodcast &&
      p.nativeState.linkTrackId == null &&
      !t.id.startsWith('incoming:');

  void _like(PlayerController p, Track t) {
    if (!_canFavorite(p, t)) return;
    HapticFeedback.lightImpact();
    unawaited(toggleDeviceFavorite(context, t.id));
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    if (track == null) return const SizedBox.shrink();
    final settings = SettingsScope.of(context);
    final theme = Theme.of(context);
    final moving = player.playing && !Motion.reduced(context);
    final tail = PhosphorTail(
      key: ObjectKey(widget.clock),
      lines: widget.lines,
      clock: widget.clock,
      frame: _frame,
      loading: widget.lyricsLoading,
      moving: moving,
      translation: settings.flag('translation'),
      pronunciation: settings.flag('lyricsPronunciation'),
      onSeek: _seek,
    );
    final header = _NowPlaying(
      track: track,
      liked: track.favorite,
      onLike: _canFavorite(player, track) ? () => _like(player, track) : null,
      onAddToPlaylist: widget.onAddToPlaylist,
    );
    final compactHeader = _NowPlaying(
      track: track,
      liked: track.favorite,
      onLike: _canFavorite(player, track) ? () => _like(player, track) : null,
      onAddToPlaylist: widget.onAddToPlaylist,
      compact: true,
    );
    final spectrum = PhosphorSpectrum(
      signal: _signal(player, track),
      frame: _frame,
      position: () => player.position,
    );
    final controls = PhosphorControls(
      player: player,
      frame: _frame,
      mode: _mode(player),
      sleep: widget.options.sleep,
      onSeek: _seek,
      onScrub: widget.clock.sync,
      onMode: player.isRadio || player.isPodcast
          ? null
          : () {
              HapticFeedback.selectionClick();
              player.playMode = player.nextPlayMode;
            },
      onModes: () => showPlayModeSheet(context, player),
      onQueue: () => showQueue(context, player),
    );
    final status = _StatusLine(
      options: widget.options,
      track: track,
      player: player,
      onCast: widget.onCast,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      // 队列、信号路径等应用面板打开时读到荧光屏的配色。
      child: Theme(
        data: theme.copyWith(
          extensions: [...theme.extensions.values, PhosphorTone.colors],
        ),
        child: Material(
          color: PhosphorTone.bg,
          child: PhosphorScreen(
            frame: _frame,
            channel: track.id,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  final top = _TopBar(
                    source: _source(context, player),
                    onClose: widget.onClose,
                    onSettings: widget.onSettings,
                  );
                  if (box.maxWidth > box.maxHeight && box.maxWidth >= 600) {
                    return Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            children: [
                              top,
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  0,
                                  12,
                                  0,
                                ),
                                child: compactHeader,
                              ),
                              const Spacer(),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  0,
                                  12,
                                  0,
                                ),
                                child: Column(children: [controls, status]),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          flex: 6,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 20, 24, 16),
                            child: Column(
                              children: [
                                spectrum,
                                const SizedBox(height: 12),
                                Expanded(child: tail),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      top,
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              header,
                              const SizedBox(height: 14),
                              spectrum,
                              const SizedBox(height: 14),
                              Expanded(child: tail),
                              const SizedBox(height: 14),
                              controls,
                              status,
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _source(BuildContext context, PlayerController player) {
    final l10n = context.l10n;
    final target = widget.options.target;
    return player.isPodcast
        ? l10n.podcasts
        : target.isLocal
        ? l10n.localAllTracks
        : l10n.playingOnDevice(target.displayName(l10n));
  }
}

/// 曲目 ID 的短写，像进程号一样挂在命令后面。
String _slug(String id) {
  final hash = id.codeUnits.fold(7, (h, c) => (h * 31 + c) & 0xFFFFF);
  return hash.toRadixString(16).padLeft(5, '0');
}

String _mode(PlayerController p) => p.isRadio
    ? 'live'
    : p.isPodcast
    ? 'podcast'
    : switch (p.playMode) {
        PlayMode.sequential => 'in order',
        PlayMode.loopAll => 'loop all',
        PlayMode.loopOne => 'loop one',
        PlayMode.shuffle => 'shuffle',
        PlayMode.smartRadio => 'smart radio',
      };

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.source,
    required this.onClose,
    required this.onSettings,
  });

  final String source;
  final VoidCallback onClose, onSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget button(PlayerGlyphKind kind, String label, VoidCallback onTap) =>
        Pressable(
          semanticLabel: label,
          onTap: onTap,
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: PlayerGlyph(kind, color: PhosphorTone.dim, size: 24),
            ),
          ),
        );
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            button(PlayerGlyphKind.close, l10n.closePlayer, onClose),
            Expanded(
              child: Text(
                'tty1 · $source',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: terminalText(12, PhosphorTone.faint),
              ),
            ),
            button(PlayerGlyphKind.more, l10n.playbackSettings, onSettings),
          ],
        ),
      ),
    );
  }
}

/// `$ now-playing` 和它的输出：荧光封面、曲名（换歌时逐字打出）、艺人、专辑。
class _NowPlaying extends StatelessWidget {
  const _NowPlaying({
    required this.track,
    required this.liked,
    required this.onLike,
    required this.onAddToPlaylist,
    this.compact = false,
  });

  final Track track;
  final bool liked;

  /// 横屏矮屏：不打印命令行，封面缩小。
  final bool compact;
  final VoidCallback? onLike, onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = track.title.isEmpty ? l10n.unknownTrack : track.title;
    final meta = [
      ?trackFormat(track.quality),
      if (track.duration > Duration.zero) formatDuration(track.duration),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compact) ...[
          // 换歌时命令重新打一遍，像重新执行。
          Row(
            children: [
              Text(
                r'$ ',
                style: terminalText(
                  12.5,
                  PhosphorTone.accent,
                ).copyWith(shadows: PhosphorTone.glow(.6)),
              ),
              Expanded(
                child: _TypeOn(
                  key: ValueKey('cmd ${track.id}'),
                  text: 'now-playing --track ${_slug(track.id)}',
                  style: terminalText(12.5, PhosphorTone.dim),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhosphorCover(
              key: ValueKey(track.id),
              size: compact ? 64 : 84,
              onDoubleTap: onLike,
              child: CoverImage(track.cover, radius: 0, border: false),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _TypeOn(
                          key: ValueKey(track.id),
                          text: title,
                          style: terminalText(
                            17,
                            PhosphorTone.ink,
                            weight: FontWeight.w500,
                          ).copyWith(height: 1.3, shadows: PhosphorTone.glow()),
                        ),
                      ),
                      if (liked)
                        Padding(
                          padding: const EdgeInsets.only(left: 6, top: 2),
                          child: Text(
                            '*',
                            semanticsLabel: l10n.favorite,
                            style: terminalText(17, PhosphorTone.accent),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  _Field(track.artist, PhosphorTone.dim, 13),
                  if (track.album.isNotEmpty)
                    _Field(track.album, PhosphorTone.faint, 12),
                  if (meta.isNotEmpty || onAddToPlaylist != null)
                    Row(
                      children: [
                        Expanded(child: _Field(meta, PhosphorTone.faint, 11)),
                        if (onAddToPlaylist case final add?)
                          Pressable(
                            semanticLabel: l10n.addToPlaylist,
                            onTap: add,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
                              child: Text(
                                '[+list]',
                                style: terminalText(11, PhosphorTone.accent),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field(this.text, this.color, this.size);

  final String text;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: terminalText(size, color),
  );
}

/// 新内容像被终端打印出来一样逐字出现；关闭动效时直接显示。
class _TypeOn extends StatefulWidget {
  const _TypeOn({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_TypeOn> createState() => _TypeOnState();
}

class _TypeOnState extends State<_TypeOn> with SingleTickerProviderStateMixin {
  late final List<String> _chars = widget.text.characters.toList();
  late final AnimationController _type = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_chars.length * 28).clamp(160, 620)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_type.isDismissed) {
      Motion.reduced(context) ? _type.value = 1 : _type.forward();
    }
  }

  @override
  void dispose() {
    _type.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _type,
    builder: (context, _) {
      final n = (_type.value * _chars.length).ceil();
      return Text(
        _chars.take(n).join(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: widget.text,
        style: widget.style,
      );
    },
  );
}

/// 最底下一行：左边是输出到哪（点开投送），右边是信号路径结论（点开信号路径）。
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.options,
    required this.track,
    required this.player,
    required this.onCast,
  });

  final PlayerOptions options;
  final Track track;
  final PlayerController player;
  final VoidCallback onCast;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = terminalText(11, PhosphorTone.faint);
    final error = player.canRetryCloud ? player.errorLabel(l10n) : null;
    return ListenableBuilder(
      listenable: options,
      builder: (context, _) {
        final target = options.target;
        final inputs = signalInputsOf(context, options, track);
        final verdict = signalVerdict(inputs);
        final format = trackFormat(inputs.quality);
        Widget segment(String semantic, VoidCallback onTap, Widget child) =>
            Pressable(
              semanticLabel: semantic,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: child,
              ),
            );
        return Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: PhosphorTone.line)),
          ),
          child: Row(
            children: [
              Flexible(
                child: segment(
                  l10n.playTo,
                  onCast,
                  Text(
                    '→ ${target.displayName(l10n)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: target.isLocal
                          ? PhosphorTone.faint
                          : PhosphorTone.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              if (error case final message?)
                Expanded(
                  child: segment(
                    l10n.retry,
                    player.retryCloudPlayback,
                    Text(
                      'err: $message  [${l10n.retry}]',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: style.copyWith(color: PhosphorTone.ink),
                    ),
                  ),
                )
              else
                Expanded(
                  child: segment(
                    l10n.openSignalPath,
                    () => showSignalPath(context, options),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: verdict.label(l10n),
                            style: TextStyle(
                              color: verdict.pure
                                  ? PhosphorTone.accent
                                  : PhosphorTone.dim,
                            ),
                          ),
                          if (format case final f?) TextSpan(text: '  $f'),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: style,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
