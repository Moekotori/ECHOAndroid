import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../../../design/page_activity.dart';
import '../../../design/visual_ticks.dart';
import '../../library/track.dart';
import '../../lyrics/catbot/catbot_signal.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../lyrics/phosphor/phosphor_cover.dart';
import '../../lyrics/phosphor/phosphor_crt.dart';
import '../../lyrics/phosphor/phosphor_spectrum.dart';
import '../../lyrics/phosphor/phosphor_tail.dart';
import '../../lyrics/phosphor/phosphor_tone.dart';
import '../../lyrics/terminal/terminal_tone.dart';
import '../../../l10n/localization.dart';
import '../../../preview/sample_catbot_signal.dart';
import '../../player/catbot_live_signal.dart';
import '../../player/player_controller.dart';
import '../../settings/settings_controller.dart';

/// 「终端」在上屏的无控件拼装：一台只读的绿色荧光屏。
///
/// 左栏是荧光封面、逐字打出的曲名歌手和已播/总时长文字、底部一条频谱；
/// 右栏整幅给作者的歌词尾随 [PhosphorTail]。作者的顶栏（关闭/设置）、
/// `[+list]`、封面双击收藏、方块进度条、Mode/Prev/Play/Next/Queue 五键和
/// 底部可点的状态行都不拼，歌词行的点击定位传空函数。
class DuoPhosphorSkin extends StatefulWidget {
  const DuoPhosphorSkin({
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
  State<DuoPhosphorSkin> createState() => _DuoPhosphorSkinState();
}

class _DuoPhosphorSkinState extends State<DuoPhosphorSkin>
    with VisualTicks, PageActivity {
  /// 动效时钟（秒）：歌词打字、光标闪烁和荧屏颗粒都跟着它走。
  final _frame = ValueNotifier(0.0);

  /// 频谱：本机原生播放读真实 FFT（播放中、页面可见时才订阅），样例模式用样例频谱。
  final _live = LiveCatbotSignal();
  SampleCatbotSignal? _sample;
  PlayerController? _player;

  @override
  void onPageActivityChanged(bool active) {
    if (!active) _live.listening = false;
    if (_player != null) {
      _syncFrame();
      setState(() {});
    }
  }

  CatbotSignal _signal(PlayerController player, Track track) {
    if (player.isNative) {
      _live.listening = player.playing && pageActive;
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
    _syncFrame();
  }

  /// 暂停时整屏静止（颗粒停在原处、光标常亮），跟作者的整页播放器一致。
  void _syncFrame() {
    visualRate = pageActive && _player!.playing && !Motion.reduced(context)
        ? VisualRate.display
        : null;
  }

  @override
  void onVisualTick(Duration delta) => _frame.value += delta.inMicroseconds / 1e6;

  @override
  void dispose() {
    _live.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player!;
    final track = widget.track;
    final settings = SettingsScope.of(context);
    final moving = pageActive && player.playing && !Motion.reduced(context);
    final tail = PhosphorTail(
      key: ObjectKey(widget.clock),
      lines: widget.lines,
      clock: widget.clock,
      frame: _frame,
      loading: widget.loading,
      moving: moving,
      translation: settings.flag('translation'),
      pronunciation: settings.flag('lyricsPronunciation'),
      onSeek: (_) {},
    );
    final signal = _signal(player, track);
    final spectrum = PhosphorSpectrum(
      signal: signal,
      frame: _frame,
      position: () => player.position,
    );
    // 作者的顶栏不拼，左边距照右栏留出顶边。宽屏时封面占住原本放按键面板的
    // 左栏：吃掉曲目信息与频谱之外的高度，信息排到封面下面。
    final theme = Theme.of(context);
    // 队列等应用面板打开时读到荧光屏的配色，跟作者的整页播放器一致。
    return Theme(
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
                // 横屏：左边封面在上、曲目信息在封面下、频谱贴底；右边整幅歌词日志。
                if (box.maxWidth > box.maxHeight && box.maxWidth >= 600) {
                  return Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  20,
                                  12,
                                  0,
                                ),
                                child: _NowPlaying(
                                  player: player,
                                  track: track,
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                16,
                                12,
                                16,
                              ),
                              child: spectrum,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 6,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 20, 24, 16),
                          child: tail,
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: _NowPlaying(
                        player: player,
                        track: track,
                        coverSize: 160,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      child: spectrum,
                    ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: tail,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面与曲目信息：荧光封面（无双击收藏）、逐字打出的曲名与歌手、
/// 已播/总时长的只读文字。给了边长就并排（窄屏）；不给就上下排，封面吃掉
/// 信息之外的高度。
class _NowPlaying extends StatelessWidget {
  const _NowPlaying({
    required this.player,
    required this.track,
    this.coverSize,
  });

  final PlayerController player;
  final Track track;
  final double? coverSize;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = track.title.isEmpty ? l10n.unknownTrack : track.title;
    final total = player.duration > Duration.zero
        ? formatDuration(player.duration)
        : '--:--';
    // 换歌时用新的 key 重建，电子束重新扫一遍封面。
    Widget cover(double side) => PhosphorCover(
      key: ValueKey(track.id),
      size: side,
      child: CoverImage(track.cover, radius: 0, border: false),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 换歌时曲名重新打一遍，像重新执行。
        _TypeOn(
          key: ValueKey(track.id),
          text: title,
          style: terminalText(
            18,
            PhosphorTone.ink,
            weight: FontWeight.w500,
          ).copyWith(height: 1.3, shadows: PhosphorTone.glow()),
        ),
        const SizedBox(height: 3),
        if (track.artist.isNotEmpty)
          _TypeOn(
            key: ValueKey('${track.id} artist'),
            text: track.artist,
            style: terminalText(14, PhosphorTone.dim),
          ),
        const SizedBox(height: 6),
        // 只读的已播/总时长，跟着播放走秒。
        _Elapsed(player: player, total: total),
      ],
    );
    final side = coverSize;
    if (side != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          cover(side),
          const SizedBox(width: 14),
          Expanded(child: info),
        ],
      );
    }
    // 信息先量出自然高度，封面再吃掉剩下的：左栏比余下高度宽，所以以高定边。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: LayoutBuilder(
            builder: (context, box) => cover(
              box.maxHeight.isFinite
                  ? math.max(0.0, math.min(box.maxWidth, box.maxHeight))
                  : box.maxWidth,
            ),
          ),
        ),
        const SizedBox(height: 14),
        info,
      ],
    );
  }
}

/// 已播/总时长，播放中每秒重画一次。[PlayerController.position] 是按时钟
/// 现算的，播放途中它不通知监听者（周期快照只默默校锚点），光听 player
/// 只会在换歌、暂停这些时刻刷新。
class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.player, required this.total});

  final PlayerController player;
  final String total;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_refresh);
    _sync();
  }

  @override
  void didUpdateWidget(_Elapsed old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player.removeListener(_refresh);
      widget.player.addListener(_refresh);
      _sync();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    widget.player.removeListener(_refresh);
    super.dispose();
  }

  /// 播放中走秒；暂停时位置不动，不必重画。
  void _sync() {
    if (widget.player.playing) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  void _refresh() {
    if (!mounted) return;
    _sync();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => Text(
    '${formatDuration(widget.player.position)} / ${widget.total}',
    style: terminalText(12, PhosphorTone.faint),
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
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: widget.text,
        style: widget.style,
      );
    },
  );
}
