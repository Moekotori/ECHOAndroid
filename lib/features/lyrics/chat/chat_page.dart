import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../design/visual_ticks.dart';
import '../../../l10n/localization.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'chat_bubble.dart';
import 'chat_composer.dart';
import 'chat_header.dart';
import 'chat_motion.dart';
import 'chat_timeline.dart';
import 'chat_tone.dart';

/// 「消息」：整页播放界面是一段和歌手的聊天。每句歌词是一条气泡，正在唱的这句
/// 按逐字时间一个字一个字「打」出来（只有行时间时按固定节奏打字），下一句开始前
/// 先出现「正在输入」的三个点再原地变成文字。点一条消息跳到那句，双击收藏这首歌。
///
/// 页面只读传入的状态，所有操作经回调交回播放页。逐帧只更新正在打字的气泡和进度，
/// 消息列表只在换句时重建。
class ChatLyricsPage extends StatefulWidget {
  const ChatLyricsPage({
    super.key,
    this.seekTarget,
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.hue,
    required this.lines,
    required this.clock,
    required this.playing,
    required this.duration,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    required this.onClose,
    required this.onMore,
    this.lyricsLoading = false,
    this.translation = true,
    this.pronunciation = false,
    this.canPrevious = true,
    this.canNext = true,
    this.favorite,
    this.onFavorite,
  });

  final String title, artist, album;
  final CoverArt cover;

  /// 封面色相，决定底色和当前句气泡的染色。
  final double hue;
  final List<LyricLine> lines;

  /// 歌词还在读取：显示读取中，而不是「没有歌词」。
  final bool lyricsLoading;

  /// 换行通知与歌词时间（含蓝牙延迟补偿）；进度条读 `clock.position()`。
  final LyricsClock clock;
  final Object? seekTarget;
  final bool playing;
  final Duration duration;
  final bool translation, pronunciation, canPrevious, canNext;

  /// 是否已收藏；为 null 时这首歌不能收藏。
  final bool? favorite;

  /// 设成收藏或取消收藏。
  final ValueChanged<bool>? onFavorite;
  final VoidCallback onToggle, onPrevious, onNext, onClose, onMore;
  final ValueChanged<Duration> onSeek;

  @override
  State<ChatLyricsPage> createState() => _ChatLyricsPageState();
}

class _ChatLyricsPageState extends State<ChatLyricsPage> with VisualTicks {
  final _sung = <int, ValueNotifier<double>>{};
  final _emptySung = ValueNotifier(0.0);
  final _position = ValueNotifier(Duration.zero);
  final _shape = ValueNotifier(ChatShape.empty);
  final _status = ValueNotifier(ChatStatus.listening);
  final _scroll = ScrollController();
  final _away = ValueNotifier(false);

  /// 双击收藏时弹出小红心的那条消息，过一会儿收回。
  final _heart = ValueNotifier<int?>(null);
  Timer? _heartTimer;

  // 每首只过滤一次间奏。序号保持稳定，倒序列表新增一行时能复用原有气泡。
  late List<int> _messages;
  int _shown = 0;
  int? _arriving;
  VisualRate _typingRate = VisualRate.display;

  bool get _synced =>
      widget.lines.isNotEmpty && !widget.lines.first.at.isNegative;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_measure);
    widget.clock.activeRows.addListener(_measure);
    _scroll.addListener(
      () => _away.value = _scroll.hasClients && _scroll.offset > 60,
    );
    _indexMessages();
  }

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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _typingRate = Motion.reduced(context) || MotionPreference.calmOf(context)
        ? VisualRate.motion
        : VisualRate.display;
    _measure();
  }

  @override
  void didUpdateWidget(ChatLyricsPage old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_measure);
      old.clock.activeRows.removeListener(_measure);
      widget.clock.addListener(_measure);
      widget.clock.activeRows.addListener(_measure);
      _heart.value = null;
    }
    if (old.clock != widget.clock || old.lines != widget.lines) {
      _indexMessages();
    } else {
      _measure();
    }
  }

  @override
  void onVisualTick(Duration delta) => _measure();

  void _syncRate(bool typing) {
    visualRate = !widget.playing
        ? null
        : typing
        ? _typingRate
        : widget.duration <= Duration.zero
        ? VisualRate.progress
        : VisualRate.forTrack(widget.duration, 1);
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
    _position.value = clock.position();
    if (!_synced) {
      _shown = _messages.length;
      _syncRate(false);
      _status.value = widget.playing ? ChatStatus.listening : ChatStatus.paused;
      return;
    }
    final lines = widget.lines;
    final now = _position.value - clock.delay;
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
    _status.value = !widget.playing
        ? ChatStatus.paused
        : shape.pending != null || singing
        ? ChatStatus.typing
        : ChatStatus.listening;
  }

  void _like(int k) {
    final onFavorite = widget.onFavorite;
    if (onFavorite == null) return;
    EchoHaptics.lightImpact(context);
    if (widget.favorite != true) onFavorite(true);
    _heart.value = k;
    _heartTimer?.cancel();
    _heartTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) _heart.value = null;
    });
  }

  @override
  void dispose() {
    widget.clock.removeListener(_measure);
    widget.clock.activeRows.removeListener(_measure);
    _heartTimer?.cancel();
    for (final value in _sung.values) {
      value.dispose();
    }
    _emptySung.dispose();
    _position.dispose();
    _shape.dispose();
    _status.dispose();
    _scroll.dispose();
    _away.dispose();
    _heart.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    final tone = ChatTone.of(colors.brightness, widget.hue);
    final l10n = context.l10n;
    final name = widget.artist.trim().isEmpty
        ? l10n.unknownArtist
        : widget.artist;
    final title = widget.title.trim().isEmpty
        ? l10n.unknownTrack
        : widget.title;
    final chat = Column(
      children: [
        SizedBox(height: MediaQuery.paddingOf(context).top),
        ChatHeader(
          tone: tone,
          cover: widget.cover,
          name: name,
          title: title,
          status: _status,
          favorite: widget.favorite,
          onFavorite: widget.onFavorite == null
              ? null
              : () => widget.onFavorite!(!(widget.favorite ?? false)),
          onClose: widget.onClose,
          onMore: widget.onMore,
        ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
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
                      _heart,
                      widget.clock.activeRows,
                    ]),
                    builder: (context, _) => _history(tone, title),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _away,
                  builder: (context, away, _) => _LatestChip(
                    tone: tone,
                    shown: away,
                    onTap: () {
                      final duration = Motion.of(
                        context,
                        const Duration(milliseconds: 520),
                      );
                      if (duration == Duration.zero) {
                        _scroll.jumpTo(0);
                      } else {
                        _scroll.animateTo(
                          0,
                          duration: duration,
                          curve: Curves.easeOutCubic,
                        );
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        ChatComposer(
          key: ValueKey((widget.clock, widget.seekTarget)),
          tone: tone,
          position: _position,
          duration: widget.duration,
          playing: widget.playing,
          canPrevious: widget.canPrevious,
          canNext: widget.canNext,
          onToggle: widget.onToggle,
          onPrevious: widget.onPrevious,
          onNext: widget.onNext,
          onSeek: (at) {
            widget.onSeek(at);
            _measure();
          },
        ),
      ],
    );
    return Material(
      color: tone.bg,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: tone.backdrop),
        child: SafeArea(
          top: false,
          bottom: false,
          child: useLandscapeLayout(context)
              ? Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: chat,
                  ),
                )
              : chat,
        ),
      ),
    );
  }

  Widget _history(ChatTone tone, String title) {
    final l10n = context.l10n;
    final lines = widget.lines;
    final album = widget.album.trim();
    final count = lines.isEmpty ? 1 : _shown;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      itemCount: count + 1,
      findChildIndexCallback: (key) {
        if (key is! ValueKey<int> || key.value >= count) return null;
        return count - 1 - key.value;
      },
      itemBuilder: (context, index) {
        final j = count - 1 - index;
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
            key: ValueKey(widget.lyricsLoading),
            tone: tone,
            text: widget.lyricsLoading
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
    return ChatArrive(
      key: ValueKey(j),
      animate: _arriving == j,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (synced && head) _SystemLine(tone: tone, text: _clock(line.at)),
          TickerMode(
            enabled: widget.playing || !pending,
            child: ChatBubble(
              tone: tone,
              text: line.text,
              pronunciation: widget.pronunciation ? line.pronunciation : null,
              translation:
                  widget.translation &&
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
              heart: _heart.value == k,
              onTap: synced && !pending ? () => widget.onSeek(line.at) : null,
              onDoubleTap: !pending && widget.onFavorite != null
                  ? () => _like(k)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

String _clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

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

/// 往上翻看旧消息时，底部出现「回到最新」。
class _LatestChip extends StatelessWidget {
  const _LatestChip({
    required this.tone,
    required this.shown,
    required this.onTap,
  });
  final ChatTone tone;
  final bool shown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !shown,
    child: AnimatedSlide(
      offset: shown ? Offset.zero : const Offset(0, .6),
      duration: Motion.of(context, Motion.medium),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        child: Center(
          child: Pressable(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: tone.fieldActive,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(color: Color(0x40000000), blurRadius: 14),
                ],
              ),
              child: Text(
                context.l10n.chatBackToLatest,
                style: TextStyle(
                  fontSize: 12.5,
                  color: tone.ink.withValues(alpha: .9),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
