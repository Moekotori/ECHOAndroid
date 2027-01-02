import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, VoidCallback;
import 'package:material_ui/material_ui.dart';

import '../../../design/adaptive_layout.dart';
import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../library/track.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../lyrics/terminal/terminal_blocks.dart';
import '../../lyrics/terminal/terminal_cat.dart';
import '../../lyrics/terminal/terminal_chrome.dart';
import '../../lyrics/terminal/terminal_lyrics_list.dart';
import '../../lyrics/terminal/terminal_tone.dart';
import '../../lyrics/terminal/terminal_usage.dart' show stamp;
import '../../player/player_controller.dart';
import '../../settings/settings_controller.dart';

/// Terminal Code 在上屏的无控件拼装：左栏是自画的欢迎块（方块猫、打字机
/// 曲名、队列），右栏是状态行加歌词块。作者页的顶栏（收起/⋯）、播放头、
/// 假输入框、四个按键和命令面板都不拼；欢迎块直接用 [TerminalCat]，不用
/// 会摸猫的 [TerminalWelcome]，队列也不用块头可点的 [TerminalUpNext]。
class DuoTerminalCodeSkin extends StatefulWidget {
  const DuoTerminalCodeSkin({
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
  State<DuoTerminalCodeSkin> createState() => _DuoTerminalCodeSkinState();
}

enum _Lyrics { loading, none, plain, synced }

/// 猫的「呼噜」状态：上屏不能摸猫，用永不通知的空实现。
class _NoPet implements ValueListenable<double?> {
  const _NoPet();

  @override
  double? get value => null;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

const _noPet = _NoPet();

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

class _DuoTerminalCodeSkinState extends State<DuoTerminalCodeSkin>
    with VisualTicks {
  /// 动效时钟（秒）：只在播放时走，每帧通知；暂停时整页静止。
  final _phase = ValueNotifier(0.0);
  VisualRate _rate = VisualRate.motion;
  bool _playing = false;

  _Lyrics get _state => widget.lines.isNotEmpty
      ? (widget.lines.first.at.isNegative ? _Lyrics.plain : _Lyrics.synced)
      : widget.loading
      ? _Lyrics.loading
      : _Lyrics.none;

  bool get _wordSync => widget.lines.any((l) => l.hasWords);

  String get _offset {
    final ms = widget.clock.delay.inMilliseconds;
    return ms > 0 ? '+${ms}ms' : '${ms}ms';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playing = PlayerScope.of(context).playing;
    _rate = Motion.reduced(context)
        ? VisualRate.progress
        : VisualRate.animation(context);
    _syncTicker();
  }

  void _syncTicker() {
    visualRate = _playing ? _rate : null;
  }

  @override
  void onVisualTick(Duration delta) {
    if (_playing) _phase.value += delta.inMicroseconds / 1e6;
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = TerminalTone.of(Theme.of(context).brightness);
    final size = MediaQuery.sizeOf(context);
    final em = (size.width / 30).clamp(12.5, 15.0).toDouble();
    final scaledEm = math.max(em, MediaQuery.textScalerOf(context).scale(em));
    final pad = MediaQuery.paddingOf(context);
    final split = useLandscapeLayout(context, minWidth: 520);
    // 作者横屏扣掉的是播放头与输入条的高度；这里只剩状态行，少扣一些。
    final rows = split
        ? ((size.height - pad.vertical - 160) / 35).floor().clamp(3, 8)
        : size.height >= 900
        ? 5
        : size.height >= 780
        ? 4
        : 3;
    final settings = SettingsScope.of(context);
    final translation = settings.flag('translation');
    final pronunciation = settings.flag('lyricsPronunciation');
    final Widget page;
    if (split) {
      page = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: math.min(size.width * .38, em * 27),
            child: _leftPane(tone, em),
          ),
          SizedBox(width: em * 1.5),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _lyricsColumn(tone, em, scaledEm, rows, translation,
                  pronunciation),
            ),
          ),
        ],
      );
    } else {
      page = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _leftPane(tone, em),
          SizedBox(height: em * .7),
          ..._lyricsColumn(
            tone,
            em,
            scaledEm,
            rows,
            translation,
            pronunciation,
          ),
        ],
      );
    }
    return ColoredBox(
      color: tone.bg,
      child: DefaultTextStyle(
        style: terminalText(em, tone.text),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            pad.left + 16,
            pad.top,
            pad.right + 16,
            pad.bottom + 10,
          ),
          child: page,
        ),
      ),
    );
  }

  /// 左栏固定内容，不放与歌词同高的列表；放不下时整体缩小。
  Widget _leftPane(TerminalTone t, double em) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: em * 26,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _welcome(t, em),
          SizedBox(height: em * .7),
          _queue(t, em),
          if (_state == _Lyrics.none) ...[
            SizedBox(height: em * .9),
            TerminalIdleBars(
              tone: t,
              em: em,
              phase: _phase,
              message: 'No words needed. Let the music speak.',
            ),
          ],
        ],
      ),
    ),
  );

  /// 状态行 + 歌词块。
  List<Widget> _lyricsColumn(
    TerminalTone t,
    double em,
    double scaledEm,
    int rows,
    bool translation,
    bool pronunciation,
  ) => [
    _status(t, em),
    SizedBox(height: em * .5),
    Expanded(child: _lyrics(t, em, scaledEm, rows, translation, pronunciation)),
  ];

  Widget _welcome(TerminalTone t, double em) {
    final track = widget.track;
    final subtitle = [
      if (track.artist.isNotEmpty) track.artist,
      if (track.album.isNotEmpty && track.album != track.title) track.album,
    ].join(' · ');
    return TerminalBoot(
      order: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Padding(
                padding: EdgeInsets.symmetric(vertical: em * .3),
                child: TerminalCat(
                  width: em * 5.4,
                  mood: _playing
                      ? TerminalMood.listening
                      : track.title.isEmpty
                      ? TerminalMood.ready
                      : TerminalMood.napping,
                  phase: _phase,
                  pet: _noPet,
                  tone: t,
                ),
              ),
              SizedBox(width: em),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    termText('Welcome back!', em * .82, t.muted),
                    TerminalTypeText(
                      track.title.isEmpty ? 'Ready when you are' : track.title,
                      style: terminalText(
                        em * 1.15,
                        t.text,
                        weight: FontWeight.w600,
                      ),
                      caret: t.accent,
                      perChar: const Duration(milliseconds: 55),
                    ),
                    termText(
                      subtitle.isEmpty ? 'ECHO · Terminal Code' : subtitle,
                      em * .82,
                      t.muted,
                    ),
                    termText(switch (_state) {
                      _Lyrics.synced => _wordSync ? 'word sync' : 'line sync',
                      _Lyrics.plain => 'text mode',
                      _Lyrics.loading => 'reading',
                      _Lyrics.none => 'no lyrics',
                    }, em * .72, t.muted),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: em * .6),
            child: Container(height: 1, color: t.accent.withValues(alpha: .35)),
          ),
        ],
      ),
    );
  }

  /// 接下来几首：优先原生队列的预告，本地播放按模式从队列推。
  List<({String id, String title, String artist})> _upNext() {
    final player = PlayerScope.of(context);
    if (player.isRadio || player.isPodcast) return const [];
    final native = player.nativeState.upcoming;
    if (native.isNotEmpty) return native.take(8).toList();
    final track = player.track;
    switch (player.playMode) {
      case PlayMode.loopOne:
        return [
          if (track != null) (id: track.id, title: track.title, artist: track.artist),
        ];
      case PlayMode.shuffle:
        final next = player.shuffledNext;
        return [
          if (next != null) (id: next.id, title: next.title, artist: next.artist),
        ];
      case PlayMode.sequential ||
          PlayMode.loopAll ||
          PlayMode.smartRadio:
        final q = player.sampleQueue;
        final i = player.sampleQueueIndex;
        if (i < 0) return const [];
        return [
          for (final track
              in [...q.skip(i + 1), if (player.playMode == PlayMode.loopAll) ...q.take(i)].take(8))
            (id: track.id, title: track.title, artist: track.artist),
        ];
    }
  }

  /// 队列块：布局照作者 TerminalUpNext 的正文，块头不接手势。
  Widget _queue(TerminalTone t, double em) {
    final upcoming = _upNext();
    final rowH = MediaQuery.textScalerOf(context).scale(em * .86) * 1.45 + 2;
    return TerminalBoot(
      order: 1,
      child: TerminalBlock(
        tone: t,
        em: em,
        title: 'Queue',
        call: _modeLabel(PlayerScope.of(context).playMode),
        dot: upcoming.isEmpty ? t.muted : t.ok,
        result: upcoming.isEmpty
            ? 'Nothing queued after this track'
            : '${upcoming.length} up next',
        child: Padding(
          padding: EdgeInsets.only(left: em * 2.4, top: em * .4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, track) in upcoming.take(5).indexed)
                TerminalArrive(
                  key: ValueKey('${track.id}#$i'),
                  child: SizedBox(
                    height: rowH,
                    child: Row(
                      children: [
                        termText(
                          (i + 1).toString().padLeft(2, '0'),
                          em * .76,
                          i == 0 ? t.accent : t.muted,
                        ),
                        SizedBox(width: em * .7),
                        Flexible(
                          child: termText(
                            track.title,
                            em * .86,
                            i == 0 ? t.text : t.future,
                          ),
                        ),
                        if (track.artist.isNotEmpty)
                          Flexible(
                            child: termText(
                              '  ${track.artist}',
                              em * .76,
                              t.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 状态行：转动的符号、扫光的动词、呼吸点与 LIVE/PAUSED；没有作者页里
  /// 可点的括号按钮。
  Widget _status(TerminalTone t, double em) => TerminalBoot(
    order: 2,
    child: ValueListenableBuilder<double>(
      valueListenable: _phase,
      builder: (context, phase, _) {
        final running = _playing && !Motion.reduced(context);
        final synced = _state == _Lyrics.synced;
        final pos = widget.clock.position();
        final beat = synced ? widget.clock.value ~/ 2 : pos.inSeconds ~/ 12;
        final verb = _playing ? '${_verbs[beat % _verbs.length]}…' : 'Paused';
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
            Opacity(
              opacity: running ? .55 + .45 * (.5 + .5 * math.cos(phase * math.pi * 1.4)) : 1.0,
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (_playing ? t.ok : t.muted).withValues(alpha: .9),
                ),
              ),
            ),
            termText(
              _playing ? 'LIVE' : 'PAUSED',
              em * .76,
              _playing ? t.ok : t.muted,
              weight: FontWeight.w600,
            ),
            termText(stamp(pos), em * .82, t.muted),
          ],
        );
      },
    ),
  );

  /// 歌词块：`● Lyrics (call)` 的头加正文。同步歌词交给作者的
  /// [TerminalLyricsList]（不浏览、不跳转）；静态歌词用自画的 plain 列表。
  Widget _lyrics(
    TerminalTone t,
    double em,
    double scaledEm,
    int rows,
    bool translation,
    bool pronunciation,
  ) {
    final lines = widget.lines;
    final state = _state;
    final hasTranslation =
        translation && lines.any((l) => l.translationFor('')?.isNotEmpty ?? false);
    final hasPronunciation =
        pronunciation && lines.any((line) => line.pronunciation?.isNotEmpty ?? false);
    final listH = TerminalLyricsList.heightFor(
      rows,
      scaledEm,
      translation: hasTranslation,
      pronunciation: hasPronunciation,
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
      // 无歌词时的起伏方块放在左栏，这里只留块头。
      _Lyrics.loading => SizedBox(
        key: const ValueKey('loading'),
        height: em * 3,
      ),
      _Lyrics.none => SizedBox(key: const ValueKey('none'), height: em * 3),
      _Lyrics.plain => Padding(
        key: const ValueKey('plain'),
        padding: EdgeInsets.only(left: em * .4),
        child: ShaderMask(
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
            stops: [0, .8, 1],
          ).createShader(r),
          // 静态歌词的主列表：从顶部正序读，下屏翻页时宿主滚这只列表。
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
            lines: lines,
            clock: widget.clock,
            frame: _phase,
            tone: t,
            em: em,
            cursor: null,
            moving: _playing && !Motion.reduced(context),
            translation: translation,
            pronunciation: pronunciation,
            offsetLabel: _offset,
            // 触摸被外层 AbsorbPointer 拦下，回调只是落空。
            onBrowse: (_) {},
            onSeek: (_) {},
          ),
        ),
      ),
    };
    final d = Motion.of(context, Motion.medium);
    return ListenableBuilder(
      listenable: widget.clock,
      builder: (context, _) => TerminalBoot(
        order: 3,
        child: TerminalBlock(
          tone: t,
          em: em,
          title: 'Lyrics',
          call: call,
          result: result,
          dot: state == _Lyrics.none ? t.muted : t.ok,
          busy: state == _Lyrics.loading ? _phase : null,
          expand: true,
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
      ),
    );
  }
}

String _modeLabel(PlayMode m) => switch (m) {
  PlayMode.sequential => 'in order',
  PlayMode.loopAll => 'loop all',
  PlayMode.loopOne => 'loop one',
  PlayMode.shuffle => 'shuffle',
  PlayMode.smartRadio => 'local smart radio',
};
