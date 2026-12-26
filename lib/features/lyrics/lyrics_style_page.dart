import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_tint.dart';
import '../../design/morph_tabs.dart';
import '../../design/motion.dart';
import '../../design/page_activity.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../plugins/plugin_appearance.dart';
import '../plugins/plugin_controller.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_scaffold.dart';
import 'hyperlane/hyperlane_preview.dart';
import 'lyrics_appearance.dart';
import 'lyrics_backdrop.dart';
import 'lyrics_style.dart';
import 'lyrics_surface.dart';
import 'styles/groove_record.dart';
import 'styles/hyperlane_style.dart';
import 'styles/legacy_lyrics_look.dart';
import 'styles/legacy_player_lyrics.dart';
import 'word_effect.dart';

/// 从播放设置等处打开样式页，盖在播放页之上。
/// 根导航上没有设置页那层 Material，这里补一层，文字样式和底色才正确。
void openLyricsStylePage(BuildContext context) => unawaited(
  Navigator.of(context, rootNavigator: true).push(
    CupertinoPageRoute<void>(
      builder: (context) => Material(
        color: EchoColors.of(context).bg,
        child: const LyricsStylePage(),
      ),
    ),
  ),
);

/// 歌词样式：每种样式用同一段样例歌词和它自带的画面实际渲染一遍，点选即生效。
class LyricsStylePage extends StatefulWidget {
  const LyricsStylePage({super.key});

  @override
  State<LyricsStylePage> createState() => _LyricsStylePageState();
}

class _LyricsStylePageState extends State<LyricsStylePage> with PageActivity {
  /// 所有预览共用的当前行，定时往下走，让换行动效也能看到。
  final _line = ValueNotifier(1);
  var _group = LyricsStyleGroup.all;
  Timer? _timer;
  bool _still = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _syncTimer();
  }

  @override
  void onPageActivityChanged(bool active) {
    _syncTimer();
    // 页面正换行时退到后台，也要暂停已经启动的隐式动画。
    setState(() {});
  }

  void _syncTimer() {
    if (_still || !pageActive) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 2600),
        (_) => _line.value = (_line.value + 1) % 4,
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _line.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = SettingsScope.of(context);
    final pluginActive =
        PluginScope.maybeOf(
          context,
        )?.activeAppearance(AppearanceKind.lyricsStyle) !=
        null;
    final current = LyricsAppearance.of(settings).style.name;
    final lines = l10n.lyricsStyleSample.split('\n');
    final styles = _group.styles;
    Widget option(LyricsStyle style) => _StyleOption(
      style: style,
      label: settingValueLabel(l10n, LyricsAppearance.styleKey, style.name),
      detail: lyricsStyleDetail(l10n, style.name),
      selected: !pluginActive && style.name == current,
      tall: _group == LyricsStyleGroup.hyperlane,
      lines: lines,
      line: _line,
      onTap: () => settings.set(LyricsAppearance.styleKey, style.name),
    );
    return TickerMode(
      enabled: pageActive,
      child: LargeTitleScaffold(
        title: l10n.lyricsStylePageTitle,
        onBack: () => Navigator.of(context).maybePop(),
        slivers: [
          PinnedHeaderSliver(
            child: Builder(
              builder: (context) => ColoredBox(
                color: EchoColors.of(context).bg,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: MorphTabs(
                    gap: 16,
                    index: _group.index,
                    labels: [
                      for (final group in LyricsStyleGroup.values)
                        switch (group) {
                          LyricsStyleGroup.all => l10n.all,
                          LyricsStyleGroup.hyperlane => 'Hyperlane',
                          LyricsStyleGroup.classic => l10n.lyricsGroupClassic,
                          LyricsStyleGroup.themed => l10n.lyricsGroupThemed,
                          LyricsStyleGroup.artwork => l10n.lyricsGroupArtwork,
                        },
                    ],
                    onChanged: (index) {
                      // 从长列表切换到短分类时不保留之前的行偏移。
                      final scroll = Scrollable.of(context).position;
                      scroll.jumpTo(scroll.minScrollExtent);
                      setState(() => _group = LyricsStyleGroup.values[index]);
                    },
                  ),
                ),
              ),
            ),
          ),
          if (pluginActive)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Text(
                  l10n.pluginLyricsAppearance,
                  style: TextStyle(
                    fontSize: 13,
                    color: EchoColors.of(context).fg3,
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            sliver: SliverList.separated(
              itemCount: (styles.length + 1) ~/ 2,
              separatorBuilder: (_, _) => const SizedBox(height: 18),
              itemBuilder: (context, row) => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = row * 2; i < row * 2 + 2; i++) ...[
                    if (i > row * 2) const SizedBox(width: 12),
                    Expanded(
                      child: i < styles.length
                          ? option(styles[i])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一格：缩略预览 + 名字 + 一句说明。选中时缩略图外圈描一道实线。
class _StyleOption extends StatelessWidget {
  const _StyleOption({
    required this.style,
    required this.label,
    required this.detail,
    required this.selected,
    required this.tall,
    required this.lines,
    required this.line,
    required this.onTap,
  });

  final LyricsStyle style;
  final String label;
  final String? detail;
  final bool selected;
  final bool tall;
  final List<String> lines;
  final ValueNotifier<int> line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final height = tall ? 388.0 : _StylePreview.height;
    return Semantics(
      selected: selected,
      child: PressHighlight(
        onTap: onTap,
        semanticLabel: label,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(
              duration: Motion.of(context, Motion.fast),
              curve: Motion.emphasized,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(19),
                border: Border.all(
                  color: selected ? c.fg : const Color(0x00000000),
                  width: 1.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Container(
                  // 发丝线描边：浅色终端预览不和页面底色糊在一起。
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: c.line),
                  ),
                  child: AspectRatio(
                    aspectRatio: _StylePreview.width / height,
                    child: FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: _StylePreview.width,
                        height: height,
                        child: _StylePreview(
                          style: style,
                          lines: lines,
                          line: line,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        color: c.fg,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (style.special)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: _SpecialMark(context.l10n.lyricsSpecialStyle),
                    ),
                  if (selected)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: c.fg,
                      ),
                    ),
                ],
              ),
            ),
            if (detail case final detail?)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
                child: Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 1.45, color: c.fg2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 名字旁的「特殊样式」：发丝线框着的小字，不抢名字。
class _SpecialMark extends StatelessWidget {
  const _SpecialMark(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c.fg3, width: .8),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 10,
          height: 1.3,
          letterSpacing: .3,
          color: c.fg2,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// 按手机宽度（360）渲染的一小段歌词页，再整体缩成缩略图：样式自带的画面 + 四行样例，当前行随 [line] 换。
class _StylePreview extends StatelessWidget {
  const _StylePreview({
    required this.style,
    required this.lines,
    required this.line,
  });

  final LyricsStyle style;
  final List<String> lines;
  final ValueNotifier<int> line;

  static const width = 360.0, height = 300.0;

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    final hue = CoverTint.of(context);
    final settings = SettingsScope.of(context);
    final fontSize = settings.number('lyricsSize');
    final effect = WordEffect.parse(settings.text(WordEffect.key));
    final cover =
        context
            .dependOnInheritedWidgetOfExactType<PlayerScope>()
            ?.notifier
            ?.track
            ?.cover ??
        const CoverArt(0);

    if (style case HyperlaneLyrics(:final look)) {
      return HyperlanePreview(
        look: look,
        cover: cover,
        lines: lines,
        line: line,
      );
    }

    if (style case LegacyPlayerLyrics(look: LegacyLyricsLook.grooveSpiral)) {
      final backdrop = style.backdrop.build(
        context,
        LyricsBackdropScene(
          cover: cover,
          hue: hue,
          colors: colors,
          line: line,
          playing: false,
        ),
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          backdrop,
          Center(
            child: SizedBox.square(
              dimension: height - 20,
              child: ValueListenableBuilder<int>(
                valueListenable: line,
                builder: (context, current, _) => GrooveRecord(
                  cover: cover,
                  current: lines[current],
                  previous: current == 0 ? '' : lines[current - 1],
                  next: lines.elementAtOrNull(current + 1) ?? '',
                  advance: () => .45,
                  sung: () => (lines[current].length / 2).floorToDouble(),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final Widget backdrop;
    final LyricsSurface surface;
    if (style.previewTone(colors, hue) case final tone?) {
      // 整页样式自绘，预览用它自带的配色。
      backdrop = ColoredBox(color: tone.background);
      surface = tone.surface;
    } else {
      final look = style.backdrop;
      backdrop = look.build(
        context,
        LyricsBackdropScene(
          cover: cover,
          hue: hue,
          colors: colors,
          line: line,
          playing: true,
        ),
      );
      surface = look.surface(colors, hue);
    }

    final row = style.rowExtent(fontSize);
    final top = height * style.anchor - row / 2;
    Widget text = ValueListenableBuilder<int>(
      valueListenable: line,
      builder: (context, current, _) => Stack(
        children: [
          for (var i = 0; i < lines.length; i++)
            AnimatedPositioned(
              key: ValueKey(i),
              duration: Motion.of(context, Motion.slow),
              curve: Motion.emphasized,
              left: 0,
              right: 0,
              top: top + (i - current) * row,
              height: row,
              child: Padding(
                padding: style.padding,
                child: style.buildLine(
                  context,
                  LyricLineState(
                    text: lines[i],
                    start: Duration(seconds: i * 4),
                    index: i,
                    offset: i - current,
                    fontSize: fontSize,
                    surface: surface,
                    effect: effect,
                    singleLine: true,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (style.edgeFade case final fade?) {
      text = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: fade.createShader,
        child: text,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: backdrop),
        IgnorePointer(child: text),
      ],
    );
  }
}
