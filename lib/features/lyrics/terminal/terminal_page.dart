import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../l10n/localization.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../lyric_line.dart';
import '../lyrics_clock.dart';
import 'terminal_blocks.dart';
import 'terminal_cat.dart';
import 'terminal_chrome.dart';
import 'terminal_commands.dart';
import 'terminal_lyrics_list.dart';
import 'terminal_tone.dart';
import 'terminal_usage.dart';

export 'terminal_blocks.dart' show TerminalSignal, TerminalTrack;
export 'terminal_commands.dart' show TerminalCommand;

/// Terminal Code：仿代理 CLI 会话的整页播放界面，封面与歌词合在一页。
///
/// 移植自 PC 端 `lyrics_view/terminal_code.rs`。从上到下：顶栏、欢迎框（方块猫与曲目）、
/// 歌词（最多几行）、队列与信号路径、状态行、进度、输入框（斜杠命令）和按键。
/// 页面只读传入的状态，所有操作经回调和 [commands] 交回播放页。
class TerminalLyricsPage extends StatefulWidget {
  const TerminalLyricsPage({
    super.key,
    this.seekTarget,
    required this.track,
    required this.lines,
    required this.clock,
    required this.playing,
    required this.duration,
    required this.upNext,
    required this.mode,
    required this.signal,
    required this.commands,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    required this.onClose,
    required this.onCycleMode,
    this.onChooseMode,
    required this.onOpenQueue,
    required this.onOpenSignal,
    required this.onMore,
    this.lyricsLoading = false,
    this.sleep = 0,
    this.translation = true,
    this.pronunciation = false,
    this.offsetMs = 0,
  });

  final TerminalTrack track;
  final List<LyricLine> lines;

  /// 歌词还在读取：显示读取中，而不是「没有歌词」。
  final bool lyricsLoading;

  /// 换行通知与歌词时间；播放位置取 `clock.position()`。
  final LyricsClock clock;
  final Object? seekTarget;
  final bool playing;
  final Duration duration;
  final List<TerminalTrack> upNext;

  /// 播放方式的英文短名，例如 `loop all`。
  final String mode;
  final TerminalSignal signal;

  /// 睡眠定时剩余分钟，0 为未开。
  final int sleep;

  /// 输入框里的斜杠命令；`/cost` 由页面自己追加。
  final List<TerminalCommand> commands;
  final VoidCallback onToggle, onPrevious, onNext, onClose;
  final VoidCallback? onChooseMode;
  final VoidCallback onCycleMode, onOpenQueue, onOpenSignal;

  /// 右上角「⋯」：和其他样式一样打开播放页菜单；斜杠命令只从输入框进。
  final VoidCallback onMore;
  final ValueChanged<Duration> onSeek;
  final bool translation, pronunciation;

  /// 显示用的歌词偏移（含蓝牙延迟补偿）。
  final int offsetMs;

  @override
  State<TerminalLyricsPage> createState() => _TerminalLyricsPageState();
}

const _verbs = [
  'Listening',
  'Humming',
  'Grooving',
  'Swaying',
  'Harmonizing',
  'Vibing',
  'Crooning',
  'Resonating',
];
const _spinner = ['·', '+', '×', '*', '×', '+'];
const _browseIdle = Duration(seconds: 6);

enum _Lyrics { loading, none, plain, synced }

class _TerminalLyricsPageState extends State<TerminalLyricsPage>
    with VisualTicks {
  /// 动效时钟（秒）：只在播放时走，每帧通知；暂停时整页静止。
  final _phase = ValueNotifier(0.0);
  final _pet = ValueNotifier<double?>(null);
  VisualRate _rate = VisualRate.motion;
  DateTime? _petAt;

  final _events = <TerminalEvent>[];
  var _eventId = 0;
  final _usage = TerminalUsage();
  int? _cursor;
  Timer? _idle;
  bool _cost = false, _palette = false;

  _Lyrics get _state => widget.lines.isNotEmpty
      ? (widget.lines.first.at.isNegative ? _Lyrics.plain : _Lyrics.synced)
      : widget.lyricsLoading
      ? _Lyrics.loading
      : _Lyrics.none;
  bool get _wordSync => widget.lines.any((l) => l.hasWords);

  @override
  void initState() {
    super.initState();
    _event('✓', 'player session attached');
    if (widget.track.title.isNotEmpty) _event('✓', 'current track attached');
    _event('✓', widget.playing ? 'playback playing' : 'playback paused');
    if (!widget.lyricsLoading) _lyricsEvent();
    widget.clock.addListener(_onLine);
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rate = Motion.reduced(context)
        ? VisualRate.progress
        : VisualRate.animation(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(TerminalLyricsPage old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_onLine);
      widget.clock.addListener(_onLine);
    }
    if (old.track.id != widget.track.id) {
      if (_usage.compact()) _event('✓', '/compact · previous track summarized');
      _event('✓', 'current track attached');
      _follow();
    }
    if (old.lines != widget.lines ||
        old.lyricsLoading != widget.lyricsLoading) {
      if (!widget.lyricsLoading) _lyricsEvent();
    }
    if (old.playing != widget.playing) {
      _event('✓', widget.playing ? 'playback playing' : 'playback paused');
    }
    if (old.mode != widget.mode) _event('✓', 'play mode · ${widget.mode}');
    _syncTicker();
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onLine);
    _idle?.cancel();
    _phase.dispose();
    _pet.dispose();
    super.dispose();
  }

  void _onLine() {
    final i = widget.clock.value;
    _usage.sing(
      widget.playing ? i : null,
      i < widget.lines.length ? widget.lines[i].text : '',
    );
  }

  void _lyricsEvent() => _event('✓', switch (_state) {
    _Lyrics.synced => 'lyrics synchronized',
    _Lyrics.plain => 'plain lyrics loaded',
    _ => 'no lyrics for this track',
  });

  void _event(String mark, String message) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _events.insert(0, (
      id: _eventId++,
      time: '${two(now.hour)}:${two(now.minute)}:${two(now.second)}',
      mark: mark,
      message: message,
    ));
    if (_events.length > 3) _events.removeLast();
  }

  void _syncTicker() {
    visualRate = widget.playing || _petAt != null ? _rate : null;
  }

  @override
  void onVisualTick(Duration delta) {
    final dt = delta.inMicroseconds / 1e6;
    _usage.advance(widget.clock.position(), widget.playing);
    if (_petAt case final at?) {
      final s = DateTime.now().difference(at).inMicroseconds / 1e6;
      if (s >= TerminalCat.petSeconds) {
        _petAt = null;
        _pet.value = null;
        _syncTicker();
      } else {
        _pet.value = s;
      }
    }
    if (widget.playing) _phase.value += dt;
  }

  void _petCat() {
    if (Motion.reduced(context)) return;
    EchoHaptics.selectionClick(context);
    if (_petAt == null) setState(() => _event('♥', 'cat petted · purring'));
    _petAt = DateTime.now();
    _syncTicker();
  }

  void _browse(int delta) {
    if (_state != _Lyrics.synced) return;
    final base = _cursor ?? widget.clock.value;
    final to = (base + delta).clamp(0, widget.lines.length - 1);
    if (_cursor == null) _event('›', 'browsing lyrics');
    setState(() => _cursor = to);
    _idle?.cancel();
    _idle = Timer(_browseIdle, _follow);
  }

  void _follow() {
    _idle?.cancel();
    if (_cursor != null && mounted) setState(() => _cursor = null);
  }

  void _seek(Duration at) {
    _follow();
    widget.onSeek(at);
    setState(() => _event('✓', 'seek ${stamp(at)}'));
  }

  void _run(TerminalCommand c) {
    setState(() {
      _palette = false;
      _event('/', c.name);
    });
    c.run();
  }

  List<TerminalCommand> get _commands => [
    ...widget.commands,
    TerminalCommand(
      '/cost',
      'What this session cost',
      () => setState(() => _cost = !_cost),
      value: _cost ? 'shown' : null,
    ),
  ];

  String get _offset {
    final ms = widget.offsetMs;
    return ms > 0 ? '+${ms}ms' : '${ms}ms';
  }

  @override
  Widget build(BuildContext context) {
    final tone = TerminalTone.of(Theme.of(context).brightness);
    final size = MediaQuery.sizeOf(context);
    final em = (size.width / 30).clamp(12.5, 15.0);
    final scaledEm = math.max(em, MediaQuery.textScalerOf(context).scale(em));
    final pad = MediaQuery.paddingOf(context);
    final bottom = pad.bottom + 10;
    final split = useLandscapeLayout(context, minWidth: 520);
    final rows = split
        ? ((size.height - pad.vertical - 200) / 35).floor().clamp(3, 8)
        : size.height >= 900
        ? 5
        : size.height >= 780
        ? 4
        : 3;
    final promptH = em * 2.41 + 2;
    final topBar = TerminalBoot(
      order: 0,
      child: TerminalTopBar(
        tone: tone,
        em: em,
        playing: widget.playing,
        phase: _phase,
        onClose: widget.onClose,
        onMenu: () {
          setState(() => _palette = false);
          widget.onMore();
        },
      ),
    );
    final welcome = TerminalBoot(
      order: 1,
      child: TerminalWelcome(
        tone: tone,
        em: em,
        track: widget.track,
        mood: widget.playing
            ? TerminalMood.listening
            : widget.track.title.isEmpty
            ? TerminalMood.ready
            : TerminalMood.napping,
        mode: switch (_state) {
          _Lyrics.synced => _wordSync ? 'word sync' : 'line sync',
          _Lyrics.plain => 'text mode',
          _Lyrics.loading => 'reading',
          _Lyrics.none => 'no lyrics',
        },
        phase: _phase,
        pet: _pet,
        events: _events,
        onPet: _petCat,
      ),
    );
    final short = size.height - pad.vertical < scaledEm * 39;
    final echo = TerminalBoot(order: 2, child: _echo(tone, em));
    final lyrics = [
      if (!split || !short) echo,
      TerminalBoot(
        order: 3,
        child: _lyrics(tone, em, scaledEm, rows, split && short),
      ),
    ];
    final info = TerminalBoot(order: 4, child: _info(tone, em));
    final controls = [
      TerminalBoot(order: 5, child: _status(tone, em)),
      SizedBox(height: em * .3),
      TerminalBoot(
        order: 5,
        child: TerminalPlayhead(
          tone: tone,
          em: em,
          frame: _phase,
          position: widget.clock.position,
          duration: widget.duration,
          onSeek: _seek,
          track: widget.seekTarget ?? widget.track.id,
        ),
      ),
      SizedBox(height: em * .4),
      TerminalBoot(order: 6, child: _prompt(tone, em)),
      SizedBox(height: em * .6),
      TerminalBoot(
        order: 6,
        child: _keys(
          tone,
          em,
          compact: split || size.width - pad.horizontal - 32 < scaledEm * 25,
        ),
      ),
    ];
    final page = Padding(
      padding: EdgeInsets.fromLTRB(
        pad.left + 16,
        pad.top,
        pad.right + 16,
        bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          topBar,
          SizedBox(height: em * .3),
          if (split)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      primary: false,
                      padding: EdgeInsets.zero,
                      children: [
                        welcome,
                        if (short) echo,
                        SizedBox(height: em * .7),
                        SizedBox(height: scaledEm * 13, child: info),
                      ],
                    ),
                  ),
                  SizedBox(width: em * 1.5),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ListView(
                            primary: false,
                            padding: EdgeInsets.zero,
                            children: lyrics,
                          ),
                        ),
                        ...controls,
                      ],
                    ),
                  ),
                ],
              ),
            )
          else ...[
            // 竖屏内容区可以完整滚动。进度条和播放键始终留在屏幕内。
            Expanded(
              child: CustomScrollView(
                primary: false,
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!short) welcome,
                        ...lyrics,
                        if (short) welcome,
                        SizedBox(height: em * .9),
                      ],
                    ),
                  ),
                  SliverLayoutBuilder(
                    builder: (context, box) => SliverToBoxAdapter(
                      child: SizedBox(
                        height: math.max(
                          box.viewportMainAxisExtent -
                              box.precedingScrollExtent,
                          scaledEm * (_cost ? 13 : 9),
                        ),
                        child: info,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...controls,
          ],
        ],
      ),
    );
    final paletteBottom = bottom + 36 + em * .6 + promptH + 6;
    final palette = TerminalPalette(
      commands: _commands,
      tone: tone,
      em: em,
      onPick: _run,
      onDismiss: () => setState(() => _palette = false),
    );
    final fade = Motion.of(context, Motion.fast);
    return ColoredBox(
      color: tone.bg,
      child: DefaultTextStyle(
        style: terminalText(em, tone.text),
        child: Stack(
          children: [
            Positioned.fill(child: page),
            if (_palette)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _palette = false),
                ),
              ),
            Positioned(
              left: split ? size.width * .48 : pad.left + 16,
              right: pad.right + 16,
              bottom: paletteBottom,
              child: AnimatedSwitcher(
                duration: fade,
                reverseDuration: fade,
                switchInCurve: Motion.emphasized,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0, .04),
                      end: Offset.zero,
                    ).animate(a),
                    child: child,
                  ),
                ),
                child: _palette
                    ? ConstrainedBox(
                        key: const ValueKey('palette'),
                        constraints: BoxConstraints(
                          maxHeight:
                              (size.height - pad.top - paletteBottom - 12)
                                  .clamp(0.0, double.infinity),
                        ),
                        child: SingleChildScrollView(child: palette),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 这段记录要回应的请求，像用户输入一样回显，换曲时重新打字。
  Widget _echo(TerminalTone t, double em) {
    final title = widget.track.title;
    final ask = title.isEmpty
        ? 'play something and follow the lyrics'
        : _state == _Lyrics.none
        ? 'just listen to $title'
        : 'sing along with $title';
    return Padding(
      padding: EdgeInsets.only(top: em * 1.1, bottom: em * .7),
      child: Row(
        children: [
          termText('>', em, t.muted),
          SizedBox(width: em * .6),
          Expanded(
            child: TerminalTypeText(
              ask,
              style: terminalText(em, t.muted),
              caret: t.text,
            ),
          ),
        ],
      ),
    );
  }

  Widget _lyrics(
    TerminalTone t,
    double em,
    double scaledEm,
    int rows,
    bool bodyFirst,
  ) {
    final lines = widget.lines;
    final state = _state;
    final translation =
        widget.translation &&
        lines.any((l) => l.translationFor('')?.isNotEmpty ?? false);
    final listH = TerminalLyricsList.heightFor(
      rows,
      scaledEm,
      translation: translation,
      pronunciation:
          widget.pronunciation &&
          lines.any((line) => line.pronunciation?.isNotEmpty ?? false),
    );
    final (call, result) = switch (state) {
      _Lyrics.loading => ('reading…', 'Looking in tags and .lrc files'),
      _Lyrics.none => ('search', 'No lyrics found for this track'),
      _Lyrics.plain => (
        'plain text',
        'Loaded ${lines.length} lines without timestamps',
      ),
      _Lyrics.synced => (
        _wordSync ? 'follow · word sync' : 'follow · line sync',
        'Synced ${lines.length} lines · line '
            '${(widget.clock.value + 1).toString().padLeft(2, '0')}/'
            '${lines.length.toString().padLeft(2, '0')} · offset $_offset',
      ),
    };
    final Widget body = switch (state) {
      _Lyrics.loading => SizedBox(
        key: const ValueKey('loading'),
        height: em * 3,
      ),
      _Lyrics.none => TerminalIdleBars(
        key: const ValueKey('none'),
        tone: t,
        em: em,
        phase: _phase,
        message: 'No words needed. Let the music speak.',
      ),
      _Lyrics.plain => SizedBox(
        key: const ValueKey('plain'),
        height: listH,
        child: ShaderMask(
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
            stops: [0, .8, 1],
          ).createShader(r),
          child: ListView(
            padding: EdgeInsets.fromLTRB(em * 2.4, em * .4, 0, em * 2),
            children: [
              for (final l in lines)
                termText(l.text, em * 1.05, t.text, maxLines: 3),
            ],
          ),
        ),
      ),
      _Lyrics.synced => Padding(
        key: const ValueKey('synced'),
        padding: EdgeInsets.only(left: em * .4, top: em * .6),
        child: SizedBox(
          height: listH,
          child: TerminalLyricsList(
            focusFirst: bodyFirst,
            lines: lines,
            clock: widget.clock,
            frame: _phase,
            tone: t,
            em: em,
            cursor: _cursor,
            moving: widget.playing && !Motion.reduced(context),
            translation: widget.translation,
            pronunciation: widget.pronunciation,
            offsetLabel: _offset,
            onBrowse: _browse,
            onSeek: _seek,
          ),
        ),
      ),
    };
    final d = Motion.of(context, Motion.medium);
    return ListenableBuilder(
      listenable: widget.clock,
      builder: (context, _) => TerminalBlock(
        tone: t,
        em: em,
        title: 'Lyrics',
        bodyFirst: bodyFirst,
        call: call,
        result: result,
        dot: state == _Lyrics.none ? t.muted : t.ok,
        busy: state == _Lyrics.loading ? _phase : null,
        child: AnimatedSize(
          duration: d,
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: d,
            switchInCurve: Motion.emphasized,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topLeft,
              children: [...previous, ?current],
            ),
            child: body,
          ),
        ),
      ),
    );
  }

  /// 歌词之外的空间：队列和信号路径；`/cost` 打开时换成账单。
  Widget _info(TerminalTone t, double em) {
    final d = Motion.of(context, Motion.medium);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: d,
        switchInCurve: Motion.emphasized,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: _cost
            ? TerminalCostBlock(
                key: const ValueKey('cost'),
                tone: t,
                em: em,
                usage: _usage,
                onClose: () => setState(() => _cost = false),
              )
            : LayoutBuilder(
                key: const ValueKey('info'),
                builder: (context, box) {
                  // 高度不够时整块省掉，不让「Queue」标题被状态行切成半截。
                  final head = TerminalBlock.headHeight(
                    MediaQuery.textScalerOf(context).scale(em),
                  );
                  final h = box.maxHeight;
                  final signal = !h.isFinite || h >= head;
                  final queue = !h.isFinite || h >= head * 2 + em * .7;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (signal)
                        TerminalSignalBlock(
                          tone: t,
                          em: em,
                          signal: widget.signal,
                          sleep: widget.sleep,
                          onOpen: widget.onOpenSignal,
                        ),
                      if (queue) ...[
                        SizedBox(height: em * .7),
                        Expanded(
                          child: TerminalUpNext(
                            tone: t,
                            em: em,
                            tracks: widget.upNext,
                            mode: widget.mode,
                            onOpen: widget.onOpenQueue,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// 状态行：转动的符号、扫光的动词和括号里的时间、token 与花费。
  Widget _status(TerminalTone t, double em) => ValueListenableBuilder(
    valueListenable: _phase,
    builder: (context, phase, _) {
      final reduced = Motion.reduced(context);
      final playing = widget.playing;
      final browsing = _cursor;
      final running = playing && browsing == null && !reduced;
      final pos = widget.clock.position();
      final beat = _state == _Lyrics.synced
          ? widget.clock.value ~/ 2
          : pos.inSeconds ~/ 12;
      final (verb, detail) = switch (browsing) {
        final line? => (
          'Browsing ${line + 1}/${widget.lines.length}…',
          'tap a line to seek · ',
        ),
        null when playing => (
          '${_verbs[beat % _verbs.length]}…',
          '${stamp(pos)} · ↓ ${commaCount(pos.inSeconds * TerminalUsage.tokensPerSecond)}'
              ' tokens · ${dollars(_usage.cost)} · ',
        ),
        null => ('Paused', '${stamp(pos)} · '),
      };
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: em * .5,
        children: [
          SizedBox(
            width: em * 1.1,
            child: Center(
              child: termText(
                running
                    ? _spinner[(phase / .12).floor() % _spinner.length]
                    : '*',
                em,
                t.accent,
              ),
            ),
          ),
          TerminalShimmer(
            text: verb,
            phase: running ? phase : null,
            style: terminalText(em * .95, t.accent),
            glow: t.glow,
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: browsing != null ? _follow : widget.onToggle,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '($detail'),
                  TextSpan(
                    text: browsing != null
                        ? 'follow'
                        : playing
                        ? 'pause'
                        : 'play',
                    style: TextStyle(
                      color: t.text,
                      decoration: TextDecoration.underline,
                      decorationColor: t.muted,
                    ),
                  ),
                  const TextSpan(text: ')'),
                ],
              ),
              style: terminalText(em * .82, t.muted),
            ),
          ),
        ],
      );
    },
  );

  Widget _prompt(TerminalTone t, double em) {
    final tips = [
      if (_state == _Lyrics.synced) ...[
        'Tap a line to jump there',
        'Drag the lyrics to read back',
      ],
      'Type / for commands',
      'Drag the playhead to seek',
      'Pet the cat',
    ];
    final beat = _state == _Lyrics.synced
        ? widget.clock.value ~/ 4
        : widget.clock.position().inSeconds ~/ 20;
    final hint = _palette
        ? 'Pick a command'
        : _cost
        ? '/cost'
        : 'Try "${tips[beat % tips.length]}"';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        EchoHaptics.selectionClick(context);
        setState(() => _palette = !_palette);
      },
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        height: em * 2.41 + 2,
        padding: EdgeInsets.symmetric(horizontal: em * .8),
        decoration: BoxDecoration(
          border: Border.all(color: _palette ? t.accent : t.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            termText('>', em, t.muted),
            SizedBox(width: em * .6),
            if (_palette) termText('/', em, t.text),
            ValueListenableBuilder(
              valueListenable: _phase,
              builder: (context, phase, _) => Container(
                width: em * .55,
                height: em * 1.15,
                color: t.text.withValues(
                  alpha: (_palette || phase % 1.2 < .672 ? 1 : .15) * .8,
                ),
              ),
            ),
            SizedBox(width: em * .5),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.fast),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, ?current],
                ),
                child: termText(hint, em * .9, t.muted, key: ValueKey(hint)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部按键：上一首、播放暂停、下一首，右侧是播放方式（浏览时换成回到跟随）。
  Widget _keys(TerminalTone t, double em, {required bool compact}) => Row(
    children: [
      TerminalKey(
        tone: t,
        em: em,
        icon: compact ? Icons.skip_previous_rounded : null,
        label: '|< prev',
        semantics: context.l10n.previousTrack,
        onTap: widget.onPrevious,
      ),
      SizedBox(width: em * .5),
      TerminalKey(
        tone: t,
        em: em,
        accent: true,
        icon: compact
            ? (widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)
            : null,
        label: widget.playing ? '|| pause' : '> play',
        semantics: widget.playing ? context.l10n.pause : context.l10n.play,
        onTap: widget.onToggle,
      ),
      SizedBox(width: em * .5),
      TerminalKey(
        tone: t,
        em: em,
        icon: compact ? Icons.skip_next_rounded : null,
        label: 'next >|',
        semantics: context.l10n.nextTrack,
        onTap: widget.onNext,
      ),
      SizedBox(width: em * .5),
      Expanded(
        child: Align(
          alignment: Alignment.centerRight,
          child: TerminalKey(
            tone: t,
            em: em,
            label: _cursor != null ? '» follow' : widget.mode,
            semantics: _cursor != null
                ? context.l10n.terminalFollowPlayback
                : context.l10n.terminalChangeMode,
            onTap: _cursor != null ? _follow : widget.onCycleMode,
            onLongPress: _cursor == null ? widget.onChooseMode : null,
          ),
        ),
      ),
    ],
  );
}
