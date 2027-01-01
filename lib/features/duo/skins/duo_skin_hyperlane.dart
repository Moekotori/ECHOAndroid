import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../../../design/page_activity.dart';
import '../../../design/visual_ticks.dart';
import '../../../l10n/localization.dart';
import '../../../preview/sample_catbot_signal.dart';
import '../../library/track.dart';
import '../../lyrics/catbot/catbot_signal.dart';
import '../../lyrics/hyperlane/hyperlane_art.dart';
import '../../lyrics/hyperlane/hyperlane_backdrop.dart';
import '../../lyrics/hyperlane/hyperlane_frame.dart';
import '../../lyrics/hyperlane/hyperlane_look.dart';
import '../../lyrics/hyperlane/hyperlane_spectrum.dart';
import '../../lyrics/lyric_line.dart';
import '../../lyrics/lyrics_clock.dart';
import '../../lyrics/lyrics_view.dart';
import '../../lyrics/styles/hyperlane_style.dart';
import '../../lyrics/word_effect.dart';
import '../../player/catbot_live_signal.dart';
import '../../player/player_controller.dart'
    show PlayerController, PlayerScope;
import '../../settings/settings_controller.dart';

/// Hyperlane 四种 look（SP / 星流 / 折光翻页 / 镜面脉冲）在上屏的统一拼装：
/// 封面 + 完整歌词列表 + 频谱。作者的顶栏（关闭/收藏/歌词开关/更多）、进度条
/// 与传输行留在播放页，字幕台（HyperlaneStage）带点按也不搬。
///
/// 静态歌词是列表模式：[LyricsView] 是正文里最大的 Scrollable，下屏翻页由
/// 根节点驱动它滚动。
class DuoHyperlaneSkin extends StatefulWidget {
  const DuoHyperlaneSkin({
    super.key,
    required this.look,
    required this.track,
    required this.lines,
    required this.clock,
    required this.loading,
  });

  final HyperlaneLook look;
  final Track track;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool loading;

  @override
  State<DuoHyperlaneSkin> createState() => _DuoHyperlaneSkinState();
}

class _DuoHyperlaneSkinState extends State<DuoHyperlaneSkin>
    with VisualTicks, PageActivity, HyperlanePalette {
  // 与 hyperlane_player 同源：原生频谱在 250ms 窗口内插值，断流后释放旧帧。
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
  PlayerController? _player;
  VisualRate? _wanted;
  var _reduced = false;
  var _elapsedMicros = 0;

  @override
  void dispose() {
    _live.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  void onPageActivityChanged(bool active) {
    if (!active) {
      _wanted = null;
      _live.listening = false;
      visualRate = null;
    }
  }

  /// 可见 + 播放才开原生采集；切歌时丢掉上一段的峰值。
  void _syncSignal(PlayerController player) {
    final track = player.track ?? widget.track;
    final moving = pageActive && player.playing && !_reduced;
    if (_track != track.id) {
      _track = track.id;
      _live.clear();
      _frame.reset();
    }
    if (player.isNative) {
      _signal = _live;
    } else {
      if (_sample?.duration != track.duration) {
        _sample = SampleCatbotSignal(duration: track.duration);
      }
      _signal = _sample;
    }
    _wanted = moving ? VisualRate.display : null;
    _live.listening = moving && player.isNative;
    visualRate = _wanted;
  }

  @override
  void onVisualTick(Duration delta) {
    // 跟随 vsync，高刷屏合并过密的回调，避免把 10 Hz 原始帧画满屏。
    _elapsedMicros += delta == Duration.zero ? 16667 : delta.inMicroseconds;
    if (_elapsedMicros < 14000) return;
    final elapsed = _elapsedMicros;
    _elapsedMicros = 0;
    final player = _player;
    if (player == null) return;
    _frame.advance(_signal, player.position, elapsed / 1e6, calm: _reduced);
    if (_frame.resting && _signal == _live && !_live.hasFrame) {
      visualRate = null;
    } else {
      visualRate = _wanted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    _player = player;
    _reduced = Motion.reduced(context);
    _syncSignal(player);
    final ink = inkFor(widget.look, widget.track.cover);
    final settings = SettingsScope.of(context);
    final meter = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: HyperlaneSpectrum(widget.look, ink, _frame),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        HyperlaneBackdrop(
          look: widget.look,
          cover: widget.track.cover,
          frame: _frame,
          ink: ink,
        ),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final pad = math.min(32.0, box.maxWidth * .07);
              final wide =
                  box.maxWidth >= 520 && box.maxWidth > box.maxHeight * 1.09;
              final identity = _Identity(
                track: widget.track,
                look: widget.look,
                ink: ink,
                number: _queueNumber(player),
              );
              final art = HyperlaneArt(
                look: widget.look,
                // 上屏只读：trackId 传空，封面不带点按换 SP 模式。
                trackId: null,
                cover: widget.track.cover,
                frame: _frame,
                ink: ink,
                wide: true,
              );
              final lyrics = LyricsView(
                key: ObjectKey(widget.clock),
                lines: widget.lines,
                clock: widget.clock,
                style: HyperlaneLyrics(widget.look),
                surface: ink.surface,
                fontSize: settings.number('lyricsSize'),
                centered: settings.flag('centerLyrics'),
                showTranslation: settings.flag('translation'),
                translationLanguage: settings.text('lyricsTranslationLanguage'),
                showPronunciation: settings.flag('lyricsPronunciation'),
                wordHighlight: settings.flag('wordHighlight'),
                estimateWordTiming: settings.flag('estimateWordTiming'),
                highlightRomanization: settings.flag('highlightRomanization'),
                wordEffect: WordEffect.parse(settings.text(WordEffect.key)),
                // 上屏不定位；AbsorbPointer 之上再兜一层。
                onSeek: (_) {},
              );
              final body = wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 45, child: Center(child: art)),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 55,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              identity,
                              const SizedBox(height: 10),
                              Expanded(child: lyrics),
                              const SizedBox(height: 10),
                              SizedBox(height: 88, child: meter),
                            ],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 38, child: art),
                        const SizedBox(height: 8),
                        identity,
                        const SizedBox(height: 6),
                        Expanded(flex: 34, child: lyrics),
                        const SizedBox(height: 8),
                        Expanded(flex: 13, child: meter),
                      ],
                    );
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: body,
              );
            },
          ),
        ),
      ],
    );
  }

  /// 曲目编号照作者的舞台：原生播放读队列下标，样例读样例队列。
  int _queueNumber(PlayerController player) {
    final index = player.isNative
        ? (player.nativeState.queueIndex ?? 0)
        : player.sampleQueueIndex;
    return math.max(1, index + 1);
  }
}

/// 曲目信息的精简重写：编号行（SP 写 TRACK NN，星流一颗星，折光三根斜条）、
/// 大标题与歌手。观感照作者 HyperlaneStage 的 _Identity，配色取自 [HyperlaneInk]。
class _Identity extends StatelessWidget {
  const _Identity({
    required this.track,
    required this.look,
    required this.ink,
    required this.number,
  });

  final Track track;
  final HyperlaneLook look;
  final HyperlaneInk ink;
  final int number;

  @override
  Widget build(BuildContext context) {
    final sp = look == HyperlaneLook.hyperlaneSp;
    final flip = look == HyperlaneLook.prismFlip;
    final star = look == HyperlaneLook.starflow;
    final title = track.title.isEmpty ? context.l10n.unknownTrack : track.title;
    final name = (sp || flip) && title.codeUnits.every((u) => u < 128)
        ? title.toUpperCase()
        : title;
    final artistColor = sp
        ? Color.lerp(ink.blue, Colors.white, .63)!
        : flip
        ? const Color(0xffd2dcff)
        : const Color(0xffeee8fa);
    return LayoutBuilder(
      builder: (context, box) {
        final size = (box.maxWidth * .09).clamp(24.0, 38.0);
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: box.maxWidth,
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: [
                  if (star)
                    Icon(Icons.auto_awesome_rounded, size: 14, color: ink.gold)
                  else
                    for (final color in flip
                        ? [ink.blue, ink.violet, ink.pink]
                        : [
                            ink.blue,
                            ink.blue.withValues(alpha: .66),
                            ink.blue.withValues(alpha: .35),
                          ])
                      Transform(
                        transform: Matrix4.skewX(-.42),
                        alignment: Alignment.center,
                        child: Container(
                          margin: const EdgeInsets.only(left: 3),
                          height: 10,
                          width: 5,
                          color: color,
                        ),
                      ),
                  const SizedBox(width: 9),
                  if (sp) ...[
                    Flexible(
                      child: Text(
                        'TRACK ${number.toString().padLeft(2, '0')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink.blue,
                          fontSize: 10,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Container(
                      height: 1,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            (star ? ink.gold : ink.blue).withValues(alpha: .6),
                            (star ? ink.gold : ink.blue).withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ink.surface.ink,
                fontSize: size,
                height: 1.19,
                letterSpacing: star ? .22 : -.35,
                fontWeight: FontWeight.w800,
                fontStyle: flip ? FontStyle.italic : FontStyle.normal,
                shadows: const [
                  Shadow(
                    color: Color(0x500a0620),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
            if (track.artist.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: math.max(14, size * .49),
                    height: 1.25,
                    fontWeight: FontWeight.w500,
                    letterSpacing: .32,
                    color: artistColor,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    },
    );
  }
}
