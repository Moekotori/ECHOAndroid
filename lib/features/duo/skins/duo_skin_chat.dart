import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../../l10n/localization.dart';
import '../../library/track.dart';
import '../../lyrics/chat/chat_bubble.dart';
import '../../lyrics/chat/chat_header.dart' show ChatStatus;
import '../../lyrics/chat/chat_motion.dart';
import '../../lyrics/chat/chat_timeline.dart';
import '../../lyrics/chat/chat_tone.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../player/player_controller.dart';
import '../../settings/settings_controller.dart';

/// 「消息」在上屏的无控件拼装：只借作者的气泡、打字机、入场动效与时间线
/// 状态机，把顶栏收起/更多、收藏键和底部输入条（进度、上一首/播放/下一首、
/// 发送）换成一块自画的头像 + 曲名 + 状态行。气泡不接点按与双击，也没有
/// 「回到最新」胶囊——列表反向排列，永远跟到最新。
class DuoChatSkin extends StatefulWidget {
  const DuoChatSkin({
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
  State<DuoChatSkin> createState() => _DuoChatSkinState();
}

class _DuoChatSkinState extends State<DuoChatSkin> with VisualTicks {
  // 每句已「打」出的字符数；只有 live 气泡逐帧读它。
  final _sung = <int, ValueNotifier<double>>{};
  final _emptySung = ValueNotifier(0.0);
  final _shape = ValueNotifier(ChatShape.empty);
  final _status = ValueNotifier(ChatStatus.listening);

  /// 每首只过滤一次间奏，序号保持稳定。
  late List<int> _messages;
  int _shown = 0;
  int? _arriving;
  VisualRate _typingRate = VisualRate.display;
  bool _playing = false;

  bool get _synced =>
      widget.lines.isNotEmpty && !widget.lines.first.at.isNegative;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_measure);
    widget.clock.activeRows.addListener(_measure);
    _indexMessages();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playing = PlayerScope.of(context).playing;
    _typingRate = Motion.reduced(context) || MotionPreference.calmOf(context)
        ? VisualRate.motion
        : VisualRate.display;
    _measure();
  }

  @override
  void didUpdateWidget(DuoChatSkin old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_measure);
      old.clock.activeRows.removeListener(_measure);
      widget.clock.addListener(_measure);
      widget.clock.activeRows.addListener(_measure);
    }
    if (old.clock != widget.clock || old.lines != widget.lines) {
      _indexMessages();
    } else {
      _measure();
    }
  }

  @override
  void onVisualTick(Duration delta) => _measure();

  void _indexMessages() {
    _messages = [
      for (var k = 0; k < widget.lines.length; k++)
        if (!isChatBreak(widget.lines[k])) k,
    ];
    _measure();
    if (_synced) {
      final shape = _shape.value;
      _shown = _countThrough(shape.pending ?? shape.last);
    }
    _arriving = null;
  }

  void _syncRate(bool typing) {
    final duration = widget.track.duration;
    visualRate = !_playing
        ? null
        : typing
        ? _typingRate
        : duration <= Duration.zero
        ? VisualRate.progress
        : VisualRate.forTrack(duration, 1);
  }

  int _countThrough(int row) {
    var lo = 0, hi = _messages.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_messages[mid] <= row) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  void _measure() {
    final clock = widget.clock;
    if (!_synced) {
      // 静态歌词：作者的做法是一次全显示，不走打字机。
      _shown = _messages.length;
      _syncRate(false);
      _status.value = _playing ? ChatStatus.listening : ChatStatus.paused;
      return;
    }
    final lines = widget.lines;
    final now = clock.position() - clock.delay;
    final i = clock.startedAt(now).clamp(0, lines.length - 1);
    final sung = chatSungAt(lines[i], now, lineEnd: clock.endOf(i));
    var typing = false;
    for (final row in clock.activeRows.value) {
      final value = _sung.putIfAbsent(row, () => ValueNotifier(0.0));
      value.value = row == i
          ? sung
          : chatSungAt(lines[row], now, lineEnd: clock.endOf(row));
      if (value.value < lines[row].text.length && !isChatBreak(lines[row])) {
        typing = true;
      }
    }
    _syncRate(typing);
    final shape = chatShapeAt(lines, i, now, sung);
    if (shape != _shape.value) {
      final count = _countThrough(shape.pending ?? shape.last);
      if (count == _shown + 1) {
        _arriving = count - 1;
        WidgetsBinding.instance.addPostFrameCallback((_) => _arriving = null);
      }
      _shown = count;
      _shape.value = shape;
    }
    final last = shape.last;
    final singing =
        last >= 0 &&
        !isChatBreak(lines[last]) &&
        sung < lines[last].text.length;
    _status.value = !_playing
        ? ChatStatus.paused
        : shape.pending != null || singing
        ? ChatStatus.typing
        : ChatStatus.listening;
  }

  @override
  void dispose() {
    widget.clock.removeListener(_measure);
    widget.clock.activeRows.removeListener(_measure);
    for (final value in _sung.values) {
      value.dispose();
    }
    _emptySung.dispose();
    _shape.dispose();
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = ChatTone.of(
      EchoColors.of(context).brightness,
      widget.track.cover.hue,
    );
    _playing = PlayerScope.of(context).playing;
    final l10n = context.l10n;
    final title = widget.track.title.trim().isEmpty
        ? l10n.unknownTrack
        : widget.track.title;
    final name = widget.track.artist.trim().isEmpty
        ? l10n.unknownArtist
        : widget.track.artist;
    final chat = Column(
      children: [
        SizedBox(height: MediaQuery.paddingOf(context).top),
        _Header(
          tone: tone,
          cover: widget.track.cover,
          title: title,
          name: name,
          playing: _playing,
          status: _status,
        ),
        Expanded(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xFF000000)],
              stops: [0, .07],
            ).createShader(r),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                _shape,
                widget.clock.activeRows,
              ]),
              builder: (context, _) => _history(tone, title),
            ),
          ),
        ),
      ],
    );
    // 宽屏限宽居中（作者横屏是 680，上屏两侧留白更足）。
    return Material(
      color: tone.bg,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: tone.backdrop),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: chat,
          ),
        ),
      ),
    );
  }

  Widget _history(ChatTone tone, String title) {
    final l10n = context.l10n;
    final lines = widget.lines;
    final album = widget.track.album.trim();
    final synced = _synced;
    final count = lines.isEmpty ? 1 : _shown;
    return ListView.builder(
      // 静态歌词不反向：从顶部正序读，下屏翻页时宿主滚这只列表。
      reverse: synced,
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, 24, 16, synced ? 8 : 24),
      itemCount: count + 1,
      findChildIndexCallback: synced
          ? (key) {
              if (key is! ValueKey<int> || key.value >= count) return null;
              return count - 1 - key.value;
            }
          : null,
      itemBuilder: (context, index) {
        final j = synced ? count - 1 - index : index - 1;
        if (j < 0) {
          return _SystemLine(
            key: const ValueKey(-1),
            tone: tone,
            text: album.isEmpty
                ? l10n.chatNowPlaying(title)
                : '${l10n.chatNowPlaying(title)}  ·  $album',
          );
        }
        if (lines.isEmpty) {
          return _SystemLine(
            key: ValueKey(widget.loading),
            tone: tone,
            text: widget.loading
                ? l10n.chatLyricsLoading
                : l10n.noLyricsForTrack,
          );
        }
        return _message(tone, j, count);
      },
    );
  }

  Widget _message(ChatTone tone, int j, int count) {
    final lines = widget.lines;
    final synced = _synced;
    final shape = _shape.value;
    final k = _messages[j];
    final line = lines[k];
    final head =
        j == 0 ||
        (synced
            ? line.at - lines[_messages[j - 1]].at >= chatGroupGap
            : _messages[j - 1] != k - 1);
    final last =
        j == count - 1 ||
        (synced
            ? lines[_messages[j + 1]].at - line.at >= chatGroupGap
            : _messages[j + 1] != k + 1);
    final pending = synced && k == shape.pending;
    final current = synced && widget.clock.activeRows.value.contains(k);
    final translation = line.translationFor('')?.trim();
    final settings = SettingsScope.of(context);
    return ChatArrive(
      key: ValueKey(j),
      animate: _arriving == j,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (synced && head) _SystemLine(tone: tone, text: _clock(line.at)),
          TickerMode(
            enabled: _playing || !pending,
            child: ChatBubble(
              tone: tone,
              text: line.text,
              pronunciation: settings.flag('lyricsPronunciation')
                  ? line.pronunciation
                  : null,
              translation:
                  settings.flag('translation') &&
                      translation != null &&
                      translation.isNotEmpty
                  ? translation
                  : null,
              sung: _sung[k] ?? _emptySung,
              live: pending || current,
              pending: pending,
              lit: current,
              head: head,
              tail: last,
              depth: synced ? shape.last - k : 0,
              // 不传 onTap / onDoubleTap：气泡完全没有手势。
            ),
          ),
        ],
      ),
    );
  }
}

String _clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// 时间戳/系统提示的小胶囊（作者页里的样子）。
class _SystemLine extends StatelessWidget {
  const _SystemLine({super.key, required this.tone, required this.text});
  final ChatTone tone;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 14),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
        decoration: BoxDecoration(
          color: tone.stamp,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            letterSpacing: .5,
            color: tone.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

/// 自画头部：封面头像、在线点与状态行（正在输入/在听/已暂停），没有任何
/// 可点的东西。视觉照作者 ChatHeader 的头像与状态文字动画。
class _Header extends StatelessWidget {
  const _Header({
    required this.tone,
    required this.cover,
    required this.title,
    required this.name,
    required this.playing,
    required this.status,
  });

  final ChatTone tone;
  final CoverArt cover;
  final String title, name;
  final bool playing;
  final ValueListenable<ChatStatus> status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: tone.shadow,
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: CoverImage(cover, radius: 20, border: false),
                  ),
                ),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: AnimatedScale(
                    scale: playing ? 1 : 0,
                    duration: Motion.of(context, Motion.medium),
                    curve: playing ? Curves.easeOutBack : Curves.easeInCubic,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: tone.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: tone.bgTop, width: 2.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.2,
                    color: tone.ink,
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 16,
                  child: ValueListenableBuilder<ChatStatus>(
                    valueListenable: status,
                    builder: (context, s, _) => AnimatedSwitcher(
                      duration: Motion.of(context, Motion.medium),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...previous, ?current],
                      ),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0, .5),
                            end: Offset.zero,
                          ).animate(a),
                          child: child,
                        ),
                      ),
                      child: Text(
                        switch (s) {
                          ChatStatus.typing => l10n.chatTyping,
                          ChatStatus.listening => name,
                          ChatStatus.paused => l10n.chatPaused,
                        },
                        key: ValueKey(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: s == ChatStatus.typing
                              ? tone.accent
                              : tone.ink.withValues(alpha: .45),
                        ),
                      ),
                    ),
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
