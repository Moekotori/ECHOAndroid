import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/pressable.dart';
import '../../../design/visual_ticks.dart';
import '../../../l10n/localization.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'jizura_lyrics.dart';
import 'jizura_view.dart';

/// 「Afterglow」：整页是 JIZURA 引擎按歌词排出的文字 PV，控件薄薄一层叠在画面上。
///
/// 播放时控件几秒后隐去，点画面唤回；颜色跟随当前镜头的配色。「换一版」让引擎重新组合
/// 风格、配色与镜头，同一首歌第几版总是同一套画面。页面把歌词、时钟锚点和可见状态交给
/// 宿主页，画面由宿主页按时钟自己推算，Flutter 这边不逐帧驱动。
class JizuraLyricsPage extends StatefulWidget {
  const JizuraLyricsPage({
    super.key,
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.cover,
    required this.lines,
    required this.clock,
    required this.playing,
    required this.speed,
    required this.duration,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    required this.onClose,
    required this.onMore,
    required this.onSettings,
    required this.onSharedReroll,
    this.options = const {},
    this.perSong = true,
    this.sharedRoll = 0,
    this.lyricsLoading = false,
    this.translation = false,
    this.canPrevious = true,
    this.canNext = true,
  });

  /// 换歌时换新画面，同一首歌保持不变。
  final String trackKey;
  final String title, artist;
  final CoverArt cover;
  final List<LyricLine> lines;

  /// 歌词时间（含蓝牙延迟补偿）；交给引擎的时钟与进度条都读 `clock.now`。
  final LyricsClock clock;
  final bool playing, lyricsLoading, translation, canPrevious, canNext;
  final double speed;
  final Duration duration;
  final VoidCallback onToggle, onPrevious, onNext, onClose, onMore, onSettings;
  final ValueChanged<Duration> onSeek;

  /// 「设置 → 歌词 → Afterglow」，原样交给宿主页（见 `JizuraOptions.of`）。
  final Map<String, Object> options;

  /// 每首歌换新画面；关闭时全部歌曲共用 [sharedRoll] 那一版，「换一版」改的是它。
  final bool perSong;
  final int sharedRoll;
  final VoidCallback onSharedReroll;

  @override
  State<JizuraLyricsPage> createState() => _JizuraLyricsPageState();
}

class _JizuraLyricsPageState extends State<JizuraLyricsPage> with VisualTicks {
  JizuraCall? _call;
  var _ink = const Color(0xFFFFFFFF);
  var _paper = const Color(0xFF000000);
  var _roll = 0;
  var _chrome = true;
  var _visible = true;
  var _foreground = true;
  Timer? _hide, _resync;
  late final AppLifecycleListener _lifecycle;
  final _position = ValueNotifier(Duration.zero);

  bool get _active => _visible && _foreground;

  @override
  void onVisualTick(Duration delta) => _position.value = _now;

  Duration get _now {
    final t = widget.clock.now;
    return t.isNegative ? Duration.zero : t;
  }

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final foreground = state == AppLifecycleState.resumed;
        if (foreground == _foreground) return;
        _foreground = foreground;
        _sendActive();
      },
    );
    _position.value = _now;
    _poke();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 被别的页面盖住或在离屏页里时停表
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      _sendActive();
    }
  }

  @override
  void didUpdateWidget(JizuraLyricsPage old) {
    super.didUpdateWidget(old);
    if (old.trackKey != widget.trackKey) _roll = 0;
    if (old.trackKey != widget.trackKey ||
        !identical(old.lines, widget.lines) ||
        old.translation != widget.translation ||
        old.duration != widget.duration ||
        old.perSong != widget.perSong ||
        old.sharedRoll != widget.sharedRoll ||
        !mapEquals(old.options, widget.options)) {
      _sendLoad();
    }
    final changed = old.playing != widget.playing || old.speed != widget.speed;
    if (changed ||
        old.trackKey != widget.trackKey ||
        old.duration != widget.duration) {
      _syncClock();
      _poke();
    } else if (!widget.playing && _active && _position.value != _now) {
      _position.value = _now;
      _sendClock();
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _resync?.cancel();
    _lifecycle.dispose();
    _position.dispose();
    super.dispose();
  }

  void _ready(JizuraCall call) {
    _call = call;
    _sendLoad();
    _sendActive();
  }

  void _message(JizuraMessage message) {
    if (message['type'] != 'scheme') return;
    final ink = _hex(message['fg']), paper = _hex(message['bg']);
    if (ink == null || paper == null) return;
    if (ink != _ink || paper != _paper) {
      setState(() {
        _ink = ink;
        _paper = paper;
      });
    }
  }

  void _sendLoad() => _call?.call('load', {
    'key': widget.perSong ? widget.trackKey : 'all-songs',
    'roll': widget.perSong ? _roll : widget.sharedRoll,
    'options': widget.options,
    'title': widget.title,
    'artist': widget.artist,
    'duration': widget.duration.inMilliseconds / 1000,
    'lyrics': jizuraLrc(widget.lines, translation: widget.translation),
  });

  void _sendClock() => _call?.call('clock', {
    'pos': widget.clock.now.inMicroseconds / 1e6,
    'playing': widget.playing,
    'rate': widget.speed,
  });

  void _sendActive() {
    _call?.call('active', _active);
    _syncClock();
    if (!_active) {
      _hide?.cancel();
      visualRate = null;
    } else if (_chrome) {
      _poke();
    }
  }

  /// 回到前台时立即校准，只有可见且播放中的宿主页需要周期校时。
  void _syncClock() {
    _resync?.cancel();
    _resync = null;
    if (!_active) return;
    _position.value = _now;
    _sendClock();
    if (widget.playing && _call != null) {
      _resync = Timer.periodic(const Duration(seconds: 2), (_) => _sendClock());
    }
  }

  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _syncTicker();
    if (widget.playing && _active) {
      _hide = Timer(const Duration(milliseconds: 2800), () {
        if (!mounted) return;
        setState(() => _chrome = false);
        _syncTicker();
      });
    }
  }

  void _syncTicker() {
    visualRate =
        _chrome && _active && widget.playing && widget.duration > Duration.zero
        ? VisualRate.forTrack(widget.duration, widget.speed)
        : null;
  }

  void _tapCanvas() {
    if (_chrome && widget.playing) {
      _hide?.cancel();
      setState(() => _chrome = false);
      _syncTicker();
    } else {
      _poke();
    }
  }

  void _reroll() {
    if (widget.perSong) {
      _roll++;
      _sendLoad();
    } else {
      widget.onSharedReroll();
    }
    _poke();
  }

  void _seek(Duration at) {
    widget.onSeek(at);
    _position.value = at;
    _sendClock();
    _poke();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final synced = jizuraCanPlay(widget.lines);
    final status = widget.lyricsLoading
        ? l10n.chatLyricsLoading
        : !synced
        ? (widget.lines.isEmpty
              ? l10n.noLyricsForTrack
              : l10n.jizuraNeedsSynced)
        : null;
    final pad = MediaQuery.paddingOf(context);
    final ink = _ink;
    final text = TextStyle(color: ink, fontFamilyFallback: const ['EchoUiSC']);
    return Material(
      color: _paper,
      child: Stack(
        fit: StackFit.expand,
        children: [
          JizuraView(onReady: _ready, onMessage: _message),
          GestureDetector(behavior: HitTestBehavior.opaque, onTap: _tapCanvas),
          if (status != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: Text(
                  status,
                  textAlign: TextAlign.center,
                  style: text.copyWith(
                    fontSize: 14,
                    color: ink.withValues(alpha: .7),
                  ),
                ),
              ),
            ),
          _Fade(
            visible: _chrome || status != null,
            offset: -8,
            child: Align(
              alignment: Alignment.topCenter,
              child: _Scrim(
                color: _paper,
                top: true,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(8, pad.top + 6, 8, 24),
                  child: Row(
                    children: [
                      _IconAction(
                        icon: Icons.keyboard_arrow_down_rounded,
                        label: l10n.closePlayer,
                        color: ink,
                        onTap: widget.onClose,
                      ),
                      const Spacer(),
                      _IconAction(
                        icon: Icons.tune_rounded,
                        label: l10n.jizuraOpenSettings,
                        color: ink,
                        onTap: widget.onSettings,
                      ),
                      if (synced)
                        _IconAction(
                          icon: Icons.shuffle_rounded,
                          label: l10n.jizuraReroll,
                          color: ink,
                          onTap: _reroll,
                        ),
                      _IconAction(
                        icon: Icons.more_horiz_rounded,
                        label: l10n.moreActions,
                        color: ink,
                        onTap: widget.onMore,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _Fade(
            visible: _chrome,
            offset: 10,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _Scrim(
                color: _paper,
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(26, 44, 26, pad.bottom + 18),
                  child: _Controls(
                    page: widget,
                    position: _position,
                    ink: ink,
                    text: text,
                    onSeek: _seek,
                    onAction: _poke,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Color? _hex(Object? value) {
  if (value is! String) return null;
  var s = value.trim();
  if (!s.startsWith('#')) return null;
  s = s.substring(1);
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length != 6) return null;
  final v = int.tryParse(s, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.page,
    required this.position,
    required this.ink,
    required this.text,
    required this.onSeek,
    required this.onAction,
  });

  final JizuraLyricsPage page;
  final ValueListenable<Duration> position;
  final Color ink;
  final TextStyle text;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final total = page.duration;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox.square(
              dimension: 42,
              child: CoverImage(page.cover, radius: 8, border: false),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    page.title.isEmpty ? l10n.unknownTrack : page.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    page.artist.isEmpty ? l10n.unknownArtist : page.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.copyWith(
                      fontSize: 13,
                      color: ink.withValues(alpha: .65),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder(
          valueListenable: position,
          builder: (context, at, _) =>
              _SeekBar(at: at, total: total, ink: ink, onSeek: onSeek),
        ),
        ValueListenableBuilder(
          valueListenable: position,
          builder: (context, at, _) {
            final style = text.copyWith(
              fontSize: 11,
              color: ink.withValues(alpha: .55),
              fontFeatures: const [FontFeature.tabularFigures()],
            );
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_clock(at), style: style),
                Text(_clock(total), style: style),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _IconAction(
              icon: Icons.skip_previous_rounded,
              label: l10n.previousTrack,
              color: page.canPrevious ? ink : ink.withValues(alpha: .35),
              size: 30,
              onTap: page.canPrevious
                  ? () {
                      page.onPrevious();
                      onAction();
                    }
                  : null,
            ),
            const SizedBox(width: 30),
            _IconAction(
              icon: page.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              label: page.playing ? l10n.pause : l10n.play,
              color: ink,
              size: 42,
              onTap: () {
                page.onToggle();
                onAction();
              },
            ),
            const SizedBox(width: 30),
            _IconAction(
              icon: Icons.skip_next_rounded,
              label: l10n.nextTrack,
              color: page.canNext ? ink : ink.withValues(alpha: .35),
              size: 30,
              onTap: page.canNext
                  ? () {
                      page.onNext();
                      onAction();
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  static String _clock(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}

/// 细进度条：点按或拖动跳转，拖动时只在松手后跳一次。
class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.at,
    required this.total,
    required this.ink,
    required this.onSeek,
  });

  final Duration at, total;
  final Color ink;
  final ValueChanged<Duration> onSeek;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  double _fraction(Offset local, double width) =>
      (local.dx / width).clamp(0.0, 1.0);

  void _commit(double f) => widget.onSeek(
    Duration(milliseconds: (widget.total.inMilliseconds * f).round()),
  );

  @override
  Widget build(BuildContext context) {
    final total = widget.total.inMilliseconds;
    final played =
        _drag ??
        (total > 0 ? (widget.at.inMilliseconds / total).clamp(0.0, 1.0) : 0.0);
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: total > 0
            ? (d) => _commit(_fraction(d.localPosition, box.maxWidth))
            : null,
        onHorizontalDragStart: total > 0
            ? (d) => setState(
                () => _drag = _fraction(d.localPosition, box.maxWidth),
              )
            : null,
        onHorizontalDragUpdate: total > 0
            ? (d) => setState(
                () => _drag = _fraction(d.localPosition, box.maxWidth),
              )
            : null,
        onHorizontalDragEnd: total > 0
            ? (_) {
                final f = _drag;
                setState(() => _drag = null);
                if (f != null) _commit(f);
              }
            : null,
        child: SizedBox(
          height: 24,
          child: Center(
            child: Container(
              height: 2,
              decoration: BoxDecoration(
                color: widget.ink.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(1),
              ),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: played,
                child: Container(
                  decoration: BoxDecoration(
                    color: widget.ink,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.size = 24,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: label,
    child: Tooltip(
      message: label,
      child: SizedBox.square(
        dimension: size + 20,
        child: Icon(icon, size: size, color: color),
      ),
    ),
  );
}

/// 从画面边缘铺向内侧的半透明底，让控件在任何配色上都看得清。
class _Scrim extends StatelessWidget {
  const _Scrim({required this.color, required this.top, required this.child});

  final Color color;
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: top ? Alignment.topCenter : Alignment.bottomCenter,
        end: top ? Alignment.bottomCenter : Alignment.topCenter,
        colors: [
          color.withValues(alpha: top ? .7 : .85),
          color.withValues(alpha: top ? .7 : .85),
          color.withValues(alpha: 0),
        ],
        stops: const [0, .45, 1],
      ),
    ),
    child: child,
  );
}

class _Fade extends StatelessWidget {
  const _Fade({
    required this.visible,
    required this.offset,
    required this.child,
  });

  final bool visible;
  final double offset;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: AnimatedSlide(
        offset: Offset(0, visible ? 0 : offset / 100),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    ),
  );
}
