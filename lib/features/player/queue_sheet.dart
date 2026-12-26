import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../library/track.dart';
import 'native_queue_list.dart';
import 'play_mode_sheet.dart';
import 'player_controller.dart';
import 'player_sheet.dart';
import 'queue_motion.dart';
import 'queue_row.dart';
import '../../l10n/localization.dart';

void showQueue(BuildContext context, PlayerController player) {
  showPlayerSheet<void>(
    context,
    title: context.l10n.playQueue,
    subtitle: player.isNative || player.playMode == PlayMode.shuffle
        ? null
        : _summary(player.sampleQueue, context.l10n),
    tall: true,
    dimBackground: false,
    trailing: ListenableBuilder(
      listenable: player,
      builder: (context, _) => _ModeChip(player: player),
    ),
    builder: (context) => player.isNative
        ? NativeQueueList(player: player)
        : _QueueList(player: player),
  );
}

String _summary(List<Track> q, AppLocalizations l10n) {
  final total = q.fold(Duration.zero, (a, t) => a + t.duration);
  return l10n.trackCountAndDuration(
    l10n.trackCount(q.length),
    l10n.formatMinutes(total.inMinutes),
  );
}

class _ModeChip extends StatefulWidget {
  const _ModeChip({required this.player});
  final PlayerController player;

  @override
  State<_ModeChip> createState() => _ModeChipState();
}

class _ModeChipState extends State<_ModeChip> {
  final _hint = GlobalKey<TooltipState>();
  PlayerController get player => widget.player;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final mode = player.playMode;
    final canChange = !player.isRadio && !player.isPodcast;
    return Tooltip(
      key: _hint,
      message: l10n.choosePlayModeHint,
      triggerMode: TooltipTriggerMode.manual,
      child: PressHighlight(
        semanticLabel: l10n.playModeSemantics(mode.localizedLabel(l10n)),
        onTap: canChange
            ? () {
                EchoHaptics.selectionClick(context);
                cyclePlayMode(
                  context,
                  player,
                  onHint: () => _hint.currentState?.ensureTooltipVisible(),
                );
              }
            : null,
        onLongPress: canChange
            ? () {
                EchoHaptics.selectionClick(context);
                showPlayModeSheet(context, player);
              }
            : null,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: c.fg.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(17),
          ),
          // 换方式时胶囊宽度顺滑伸缩，图标和文字一起交接，不跳。
          child: AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.emphasized,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ModeSwap(
                  value: mode,
                  child: Icon(
                    playModeIcon(mode),
                    key: ValueKey(mode),
                    size: 17,
                    color: c.fg,
                  ),
                ),
                const SizedBox(width: 6),
                _ModeSwap(
                  value: mode,
                  child: Text(
                    mode.localizedLabel(l10n),
                    key: ValueKey(mode),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 新内容从下方升入，旧内容往上淡出。
class _ModeSwap extends StatelessWidget {
  const _ModeSwap({required this.value, required this.child});
  final PlayMode value;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    reverseDuration: Motion.of(context, Motion.fast),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Motion.exit,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.centerLeft,
      children: [...previous, ?current],
    ),
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: child.key == ValueKey(value)
              ? const Offset(0, .5)
              : const Offset(0, -.5),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    ),
    child: child,
  );
}

/// 样例队列：整条队列按原顺序排成一列，换歌时各行原地换态，列表顺滑跟到新的当前曲目，
/// 不整表重排。随机播放只列当前和下一首。
class _QueueList extends StatefulWidget {
  const _QueueList({required this.player});
  final PlayerController player;

  @override
  State<_QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<_QueueList> {
  static const _top = 6.0;

  /// 当前曲目前面露出的已播曲目数。
  static const _history = 2;

  late int? _current = _currentIndex;
  late final _scroll = ScrollController(
    initialScrollOffset: _offsetOf(_current ?? 0),
  );

  PlayerController get _player => widget.player;
  bool get _shuffled => _player.playMode == PlayMode.shuffle;

  int? get _currentIndex => _player.track == null
      ? null
      : _shuffled
      ? 0
      : _player.sampleQueueIndex;

  double _offsetOf(int index) =>
      _shuffled ? 0 : _top + math.max(0, index - _history) * QueueRow.height;

  @override
  void initState() {
    super.initState();
    _player.addListener(_changed);
  }

  @override
  void dispose() {
    _player.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    final from = _current;
    final to = _currentIndex;
    setState(() => _current = to);
    if (from == to) return;
    // 等这一帧排完版再跟，滚动范围已是新的。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      followQueueCurrent(
        _scroll,
        from: from,
        to: to,
        offsetOf: _offsetOf,
        duration: Motion.of(context, const Duration(milliseconds: 420)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final player = _player;
    final q = player.sampleQueue;
    final current = player.track;
    final shuffled = _shuffled;
    final i = _current;
    final rows = shuffled
        ? [?current, ?player.shuffledNext]
        : current == null
        ? const <Track>[]
        : q;
    return ShaderMask(
      // 底部渐隐，列表不会在边缘被生硬截断。
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
        stops: [0, .88, 1],
      ).createShader(r),
      child: CustomScrollView(
        controller: _scroll,
        shrinkWrap: true,
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: _top)),
          SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, k) {
              final t = rows[k];
              final place = i == null || k > i
                  ? QueuePlace.upcoming
                  : k == i
                  ? QueuePlace.current
                  : QueuePlace.past;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  QueueRow(
                    cover: t.cover,
                    title: t.title.isEmpty ? l10n.unknownTrack : t.title,
                    subtitle: t.artist,
                    duration: formatDuration(t.duration),
                    place: place,
                    playing: player.playing,
                    onTap: place == QueuePlace.current
                        ? null
                        : shuffled
                        ? player.next
                        : () => player.play(t, queue: q, startIndex: k),
                  ),
                  QueueNextLabel(
                    label: shuffled ? l10n.nextInShuffle : l10n.upNext,
                    open: place == QueuePlace.current,
                    player: player,
                  ),
                ],
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}
