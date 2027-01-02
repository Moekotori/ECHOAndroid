import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/backdrops/poster_palette.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_appearance.dart';
import '../lyrics/lyrics_backdrop.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_style.dart';
import '../lyrics/plugin_lyrics_appearance.dart';
import '../lyrics/lyrics_surface.dart';
import '../lyrics/lyrics_view.dart';
import '../lyrics/styles/groove_record.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import '../lyrics/styles/legacy_player_lyrics.dart';
import '../lyrics/styles/retro_player_lyrics.dart';
import '../lyrics/word_effect.dart';
import '../player/legacy_player_artwork.dart';
import '../player/player_controller.dart';
import '../player/record_sleeve.dart';
import '../player/scrapbook_artwork.dart';
import '../plugins/plugin_controller.dart';
import '../settings/settings_controller.dart';
import '../lyrics/backdrops/retro_player_backdrop.dart' show RetroPlayerLook;
import 'duo_skin.dart';
import 'duo_upper_link.dart';
import 'skins/duo_skins.dart';

/// 空态（无曲/无歌词/加载中）没有时钟；背景只读行号，恒为 0。
class _IdleLine implements ValueListenable<int> {
  const _IdleLine();

  @override
  int get value => 0;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

const _idleLine = _IdleLine();

/// 无曲时的占位封面，仅用来给样式背景取色与铺底。
const _idleCover = CoverArt(0);

/// 上屏正文的根；只读三层包裹都在它外面，测试按它找祖先。
const duoUpperContentKey = ValueKey<String>('duo-upper-content');

/// 上屏：只展示，不收任何输入。
///
/// 播放页把整页样式（拥有自己播放器的那几种）压成流光再传进来，所以这里
/// 从设置重算用户真正选的样式：整页样式走 [duoSkinFor] 的无控件拼装，其余
/// 走本文件的面板。两条路都包在 [_DuoHost] 里——触摸、焦点、无障碍三条通道
/// 全断，静态歌词的翻页由它接下屏的请求。
class DuoDisplay extends StatelessWidget {
  const DuoDisplay({
    super.key,
    required this.track,
    required this.clock,
    required this.lines,
    required this.loading,
    required this.style,
  });

  final Track? track;
  final LyricsClock? clock;
  final List<LyricLine> lines;
  final bool loading;
  final LyricsStyle style;

  /// 没有时间轴的静态歌词：上屏不会自己走，翻页来自下屏。
  static bool isPlain(List<LyricLine> lines) =>
      lines.isNotEmpty && lines.first.at.isNegative;

  /// 面板交给样式背景的场景：上屏没有封面/歌词翻页，纱按歌词页完全展开
  /// 传；版画动效与单屏同开着。
  @visibleForTesting
  static LyricsBackdropScene sceneFor({
    required CoverArt cover,
    required double hue,
    required EchoColors colors,
    required ValueListenable<int> line,
    required bool playing,
  }) => LyricsBackdropScene(
    cover: cover,
    hue: hue,
    colors: colors,
    line: line,
    playing: playing,
    reveal: () => 1,
    animateArtwork: true,
    split: false,
  );

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final selected = LyricsAppearance.of(
      settings,
      pluginStyle: selectedPluginLyricsStyle(PluginScope.maybeOf(context)),
    ).style;
    final song = track;
    final timer = clock;
    // 电台没有整页播放器，与单屏一样走面板。
    final spec = song == null || timer == null || player.isRadio
        ? null
        : duoSkinFor(selected);
    final plain = timer != null && isPlain(lines);
    if (song != null && timer != null && spec != null) {
      return _DuoHost(
        key: ValueKey(selected),
        plain: plain,
        mode: spec.mode,
        step: spec.step,
        topOnFirstFrame: spec.topOnFirstFrame,
        lines: lines,
        clock: timer,
        builder: (context, lines, clock) =>
            spec.build(context, song, lines, clock!, loading),
      );
    }
    return _DuoHost(
      key: const ValueKey('panel'),
      plain: plain,
      mode: DuoStaticMode.list,
      topOnFirstFrame: true,
      lines: lines,
      clock: timer,
      builder: (context, lines, clock) => _panel(context, player, lines, clock),
    );
  }

  Widget _panel(
    BuildContext context,
    PlayerController player,
    List<LyricLine> lines,
    LyricsClock? timer,
  ) {
    final c = EchoColors.of(context);
    final settings = SettingsScope.of(context);
    final style = this.style;
    final song = track;
    final cover = song?.cover ?? _idleCover;
    final backdrop = style.backdrop;
    final legacy = switch (style) {
      LegacyPlayerLyrics(:final look) => look,
      _ => null,
    };
    final retro = switch (style) {
      RetroPlayerLyrics(:final look) => look,
      _ => null,
    };
    final sleeveArt = retro == RetroPlayerLook.sleeve;
    // 字排海报的纸、墨、专色按真实封面的主色相取（与单屏同源），读出后
    // PosterPalette 会通知重建；其余样式沿用封面种子色相。
    Widget build(double? hue) => _panelWith(
      context: context,
      player: player,
      settings: settings,
      lines: lines,
      timer: timer,
      c: c,
      song: song,
      cover: cover,
      backdrop: backdrop,
      legacy: legacy,
      sleeveArt: sleeveArt,
      hue: hue ?? cover.hue,
    );
    if (song != null && legacy == LegacyLyricsLook.typePoster) {
      return ValueListenableBuilder<int>(
        valueListenable: PosterPalette.changes,
        builder: (context, _, _) => build(PosterPalette.hueOf(song.cover)),
      );
    }
    return build(null);
  }

  Widget _panelWith({
    required BuildContext context,
    required PlayerController player,
    required SettingsController settings,
    required List<LyricLine> lines,
    required LyricsClock? timer,
    required EchoColors c,
    required Track? song,
    required CoverArt cover,
    required LyricsBackdrop backdrop,
    required LegacyLyricsLook? legacy,
    required bool sleeveArt,
    required double hue,
  }) {
    final style = this.style;
    final tone = backdrop.surface(c, hue);
    // 「强调色跟随封面」关时与设置页一致，用墨色；开时用样式背景给出的封面强调色。
    final accent = settings.flag('coverAccent') ? tone.accent : tone.ink;
    final surface = LyricsSurface(
      ink: tone.ink,
      dim: tone.dim,
      accent: accent,
      chrome: tone.chrome,
    );
    // 播放状态与时长和单屏同源：唱片旋转、版画动效跟播放走。
    final playing = player.playing;
    final duration = player.duration;
    final scene = sceneFor(
      cover: cover,
      hue: hue,
      colors: c,
      line: timer ?? _idleLine,
      playing: playing,
    );
    final hasLyrics = song != null && timer != null && lines.isNotEmpty;
    final title = song == null
        ? ''
        : song.title.isEmpty
        ? context.l10n.unknownTrack
        : song.title;
    // 唱片袋标题与画作、海报/手帐的标题头、唱槽螺旋的唱片本体都按单屏
    // 播放页的样子搬上来；这些样式自带的构图不带外层阴影。
    final Widget artwork;
    if (song == null) {
      artwork = AspectRatio(
        aspectRatio: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: .18)),
          ),
          child: Center(
            child: Icon(
              Icons.album_rounded,
              size: 92,
              color: accent.withValues(alpha: .72),
            ),
          ),
        ),
      );
    } else if (legacy != null && !legacy.isFullBleed) {
      artwork = LegacyPlayerArtwork(
        look: legacy,
        track: song,
        title: title,
        playing: playing,
      );
    } else if (sleeveArt) {
      // 唱片袋：方角、无边、无影，与单屏 _Artwork(sleeve: true) 一致。
      artwork = CoverImage(song.cover, radius: 0, border: false);
    } else {
      artwork = AspectRatio(
        aspectRatio: 1,
        child: CoverImage(song.cover, radius: 18),
      );
    }
    final plainArt =
        song == null ||
        (legacy == null && !sleeveArt) ||
        (legacy != null && legacy.isFullBleed);
    final Widget lyrics;
    if (!hasLyrics) {
      lyrics = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            song?.title ?? 'ECHO',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: song == null ? 48 : 32,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: surface.ink,
              letterSpacing: song == null ? 6 : 0,
            ),
          ),
          if (song != null && song.artist.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              song.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 20, color: surface.accent),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            song == null
                ? context.l10n.duoWaiting
                : loading
                ? context.l10n.chatLyricsLoading
                : context.l10n.noLyricsShort,
            style: TextStyle(fontSize: 17, color: surface.dim),
          ),
        ],
      );
    } else {
      final view = LyricsView(
        key: ObjectKey(timer),
        lines: lines,
        clock: timer,
        style: style,
        surface: surface,
        fontSize: settings.number('lyricsSize'),
        centered: settings.flag('centerLyrics'),
        showTranslation: settings.flag('translation'),
        translationLanguage: settings.text('lyricsTranslationLanguage'),
        showPronunciation: settings.flag('lyricsPronunciation'),
        wordHighlight: settings.flag('wordHighlight'),
        estimateWordTiming: settings.flag('estimateWordTiming'),
        highlightRomanization: settings.flag('highlightRomanization'),
        wordEffect: WordEffect.parse(settings.text(WordEffect.key)),
        onSeek: (_) {},
      );
      lyrics = legacy == LegacyLyricsLook.grooveSpiral
          // 与单屏播放页一致：唱槽螺旋的歌词区就是唱片本身，列表只是放不下
          // 时的回落；上屏只读，seek 落空。
          ? GrooveLyricsStage(
              cover: song.cover,
              clock: timer,
              wordHighlight: settings.flag('wordHighlight'),
              duration: duration,
              showTranslation: settings.flag('translation'),
              showPronunciation: settings.flag('lyricsPronunciation'),
              translationLanguage: settings.text('lyricsTranslationLanguage'),
              onSeek: (_) {},
              playing: playing,
              loading: loading,
              child: view,
            )
          : view;
    }
    Widget? header;
    if (hasLyrics) {
      if (legacy == LegacyLyricsLook.scrapbook) {
        header = ScrapbookLyricHeading(
          title: title,
          artist: song.artist,
          cover: song.cover,
        );
      } else if (legacy != null && legacy.paperLyrics) {
        // 字排海报的纸面标题头，与单屏 player_page lyricsHeader 相同。
        header = Padding(
          padding: const EdgeInsets.fromLTRB(26, 8, 26, 10),
          child: Column(
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 23, color: surface.ink),
              ),
              Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: surface.dim, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Divider(height: 1, color: surface.chrome?.line),
            ],
          ),
        );
      } else if (sleeveArt) {
        header = RecordSleeveLyricsHeading(title: title, artist: song.artist);
      }
    }
    Widget panel = SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > box.maxHeight;
          // 唱槽螺旋横排照作者单屏的上限：装饰唱片至多半屏高（≤440），省下的宽度
          // 让给歌词唱片；否则两张唱片等大并排。
          final groovePair =
              wide && legacy == LegacyLyricsLook.grooveSpiral && hasLyrics;
          final side = groovePair
              ? math.min(box.maxHeight * .5, 440.0)
              : math.min(
                  box.maxWidth * (wide ? .36 : .54),
                  box.maxHeight * (wide ? .76 : .37),
                );
          final artBox = SizedBox.square(
            dimension: side,
            child: plainArt
                ? DecoratedBox(
                    decoration: const BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          blurRadius: 35,
                          offset: Offset(0, 14),
                          color: Colors.black38,
                        ),
                      ],
                    ),
                    child: artwork,
                  )
                : artwork,
          );
          final Widget pane;
          if (header != null) {
            pane = Column(
              children: [
                header,
                Expanded(
                  child: Align(
                    alignment: wide ? Alignment.centerLeft : Alignment.center,
                    child: lyrics,
                  ),
                ),
              ],
            );
          } else if (legacy == LegacyLyricsLook.grooveSpiral && hasLyrics) {
            // 唱槽螺旋的歌词区自己居中排唱片与字幕，不再套对齐。
            pane = lyrics;
          } else {
            pane = Align(
              alignment: wide ? Alignment.centerLeft : Alignment.center,
              child: lyrics,
            );
          }
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: box.maxWidth * .05,
              vertical: wide ? 0 : 22,
            ),
            child: Flex(
              direction: wide ? Axis.horizontal : Axis.vertical,
              children: [
                artBox,
                SizedBox(
                  width: wide ? box.maxWidth * .045 : 0,
                  height: wide ? 0 : 24,
                ),
                Expanded(child: pane),
              ],
            ),
          );
        },
      ),
    );
    // 单屏 _ChromeFollow 在歌词页把样式色板注入主题（海报/唱片袋标题读
    // EchoColors.of(context)）；上屏歌词常显，等价于完全展开的 t=1。
    final chrome = tone.chrome;
    if (chrome != null) {
      final theme = Theme.of(context);
      panel = Theme(
        data: theme.copyWith(extensions: [...theme.extensions.values, chrome]),
        child: panel,
      );
    }
    return Material(
      color: c.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [backdrop.build(context, scene), panel],
      ),
    );
  }
}

/// 上屏所有内容的根：断掉触摸、焦点与无障碍动作，并替静态歌词接下屏的
/// 翻页（[DuoUpperLink]）。
class _DuoHost extends StatefulWidget {
  const _DuoHost({
    super.key,
    required this.plain,
    required this.mode,
    required this.lines,
    required this.clock,
    required this.builder,
    this.step = 1,
    this.topOnFirstFrame = false,
  });

  /// 正在显示静态歌词：下屏会亮出翻页键。
  final bool plain;
  final DuoStaticMode mode;
  final int step;
  final bool topOnFirstFrame;
  final List<LyricLine> lines;

  /// 播放页的行时钟；无曲时为空。
  final LyricsClock? clock;

  /// 按模式给过的行与时钟：[DuoStaticMode.line] 下是合成时间轴，其余原样。
  final Widget Function(BuildContext context, List<LyricLine> lines,
      LyricsClock? clock)
  builder;

  @override
  State<_DuoHost> createState() => _DuoHostState();
}

class _DuoHostState extends State<_DuoHost> {
  final _childKey = GlobalKey();
  LyricsClock? _lineClock;
  List<LyricLine> _lineLyrics = const [];
  int _line = 0;
  int _seenPages = 0;
  Timer? _settle;
  double? _pageTarget;
  bool _published = false;

  @override
  void initState() {
    super.initState();
    final link = DuoUpperLink.instance;
    link.addListener(_onLink);
    _seenPages = link.pages;
    _syncLine();
    _publish();
    _scheduleTop();
  }

  @override
  void didUpdateWidget(covariant _DuoHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.lines, widget.lines) || old.mode != widget.mode) {
      _line = 0;
      _syncLine();
    }
    if (old.plain != widget.plain) _publish();
    if (old.topOnFirstFrame != widget.topOnFirstFrame ||
        !identical(old.lines, widget.lines)) {
      _scheduleTop();
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    final link = DuoUpperLink.instance;
    link.removeListener(_onLink);
    if (_published) link.releaseStatic(this);
    _lineClock?.dispose();
    super.dispose();
  }

  void _publish() {
    final link = DuoUpperLink.instance;
    if (widget.plain) {
      _published = true;
      link.claimStatic(this);
    } else if (_published) {
      _published = false;
      link.releaseStatic(this);
    }
  }

  /// 合成时间轴：每行一毫秒，「播放位置」就是下屏推到的行号。
  void _syncLine() {
    _lineClock?.dispose();
    _lineClock = null;
    _lineLyrics = const [];
    if (widget.mode != DuoStaticMode.line || !widget.plain) return;
    _lineLyrics = [
      for (var i = 0; i < widget.lines.length; i++)
        widget.lines[i].copyWith(at: Duration(milliseconds: i)),
    ];
    _lineClock = LyricsClock(
      lines: _lineLyrics,
      position: () => Duration(milliseconds: _line),
    );
  }

  /// 作者的列表对静态歌词把锚点停在末行；等它首帧停稳后跳回顶部。
  void _scheduleTop() {
    _settle?.cancel();
    _pageTarget = null;
    if (!widget.topOnFirstFrame || !widget.plain) return;
    _settle = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      final scroll = _mainScrollable();
      if (scroll == null || !scroll.position.hasContentDimensions) return;
      scroll.position.jumpTo(scroll.position.minScrollExtent);
    });
  }

  void _onLink() {
    final link = DuoUpperLink.instance;
    if (link.pages == _seenPages) return;
    _seenPages = link.pages;
    _page(link.direction);
  }

  void _page(int direction, {bool afterLayout = false}) {
    if (!widget.plain || direction == 0) return;
    if (widget.mode == DuoStaticMode.line) {
      if (_lineLyrics.isEmpty) return;
      _line = math.min(
        _lineLyrics.length - 1,
        math.max(0, _line + direction * math.max(1, widget.step)),
      );
      _lineClock?.sync();
      return;
    }
    final scroll = _mainScrollable();
    if (scroll == null) {
      // The deck may send its first press while the new list is being laid out.
      if (!afterLayout) {
        final lines = widget.lines;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(lines, widget.lines)) {
            _page(direction, afterLayout: true);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
      return;
    }
    final position = scroll.position;
    if (!position.hasContentDimensions) return;
    // A quick second press starts from the previous destination. The first
    // press also takes precedence over a pending initial jump to the top.
    if (_settle?.isActive == true) {
      _settle!.cancel();
      position.jumpTo(position.minScrollExtent);
    }
    final from = position.isScrollingNotifier.value
        ? _pageTarget ?? position.pixels
        : position.pixels;
    final target = (from + direction * position.viewportDimension * .8)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    _pageTarget = target;
    position.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  /// 上屏正文里最大的那只列表（歌词本体）。
  ScrollableState? _mainScrollable() {
    final context = _childKey.currentContext;
    if (context == null) return null;
    ScrollableState? best;
    void visit(Element element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final state = element.state as ScrollableState;
        if (state.position.hasContentDimensions &&
            (best == null ||
                state.position.viewportDimension >
                    best!.position.viewportDimension)) {
          best = state;
        }
      }
      element.visitChildElements(visit);
    }

    context.visitChildElements(visit);
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final lineMode = widget.mode == DuoStaticMode.line && _lineClock != null;
    final child = lineMode
        ? widget.builder(context, _lineLyrics, _lineClock)
        : widget.builder(context, widget.lines, widget.clock);
    return AbsorbPointer(
      child: ExcludeFocus(
        child: ExcludeSemantics(
          child: Material(
            color: EchoColors.of(context).bg,
            child: KeyedSubtree(
              key: duoUpperContentKey,
              child: KeyedSubtree(key: _childKey, child: child),
            ),
          ),
        ),
      ),
    );
  }
}
