import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_tint.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/select_mark.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../plugins/plugin_controller.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart';
import '../settings/settings_scaffold.dart';
import '../settings/settings_section.dart';
import 'lyrics_appearance.dart';
import 'lyrics_backdrop.dart';
import 'lyrics_style.dart';
import 'lyrics_surface.dart';
import 'plugin_lyrics_appearance.dart';
import 'word_effect.dart';

/// 从播放设置等处打开逐字高亮页，盖在播放页之上。
/// 根导航上没有设置页那层 Material，这里补一层，文字样式和底色才正确。
void openWordHighlightPage(BuildContext context) => unawaited(
  Navigator.of(context, rootNavigator: true).push(
    CupertinoPageRoute<void>(
      builder: (context) => Material(
        color: EchoColors.of(context).bg,
        child: const WordHighlightPage(),
      ),
    ),
  ),
);

/// 逐字高亮：顶部总开关；每种效果用当前歌词样式和画面实际唱一遍样例，点选即生效。
class WordHighlightPage extends StatefulWidget {
  const WordHighlightPage({super.key});

  @override
  State<WordHighlightPage> createState() => _WordHighlightPageState();
}

class _WordHighlightPageState extends State<WordHighlightPage>
    with VisualTicks {
  /// 一轮：停在行首 → 逐字唱过（末字拖长）→ 唱完停一会儿。
  static const _cycle = Duration(milliseconds: 4600);
  static const _sweepFrom = .12, _sweepTo = .78;

  /// 末字（尾音）占普通字的几倍时长。
  static const _holdWeight = 3.0;

  double _phase = 0;

  /// 所有预览共用的已唱字符数，只触发文字重绘。
  final _sweep = ValueNotifier<double>(0);

  /// 背景只需要一个不变的行号。
  final _line = ValueNotifier(0);

  String _text = '';

  /// 每个字在 UTF-16 里的起点，末项为全长。
  List<int> _starts = const [0];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final text = context.l10n.wordHighlightSample;
    if (text != _text) {
      _text = text;
      final starts = <int>[];
      var at = 0;
      for (final c in text.characters) {
        starts.add(at);
        at += c.length;
      }
      _starts = [...starts, at];
    }
    final animate =
        !Motion.reduced(context) &&
        SettingsScope.of(context).flag('wordHighlight');
    if (animate) {
      visualRate = VisualRate.animation(context);
    } else {
      visualRate = null;
      // 静止时停在唱到一半，各效果的差别仍看得出。
      _sweep.value = _charsAt(.6);
    }
  }

  @override
  void onVisualTick(Duration delta) {
    _phase = (_phase + delta.inMicroseconds / _cycle.inMicroseconds) % 1;
    final u = ((_phase - _sweepFrom) / (_sweepTo - _sweepFrom)).clamp(0.0, 1.0);
    _sweep.value = _charsAt(u);
  }

  /// 进度 [u]（0..1）对应的已唱字符数：末字按 [_holdWeight] 拉长。
  double _charsAt(double u) {
    final n = _starts.length - 1;
    if (n <= 0) return 0;
    final total = (n - 1) + _holdWeight;
    final pos = u * total;
    final i = pos < n - 1 ? pos.floor() : n - 1;
    final f = i < n - 1 ? pos - i : (pos - (n - 1)) / _holdWeight;
    return _starts[i] + (_starts[i + 1] - _starts[i]) * f.clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _sweep.dispose();
    _line.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = SettingsScope.of(context);
    final on = settings.flag('wordHighlight');
    final current = WordEffect.parse(settings.text(WordEffect.key));
    final style = LyricsAppearance.of(
      settings,
      pluginStyle: selectedPluginLyricsStyle(PluginScope.maybeOf(context)),
    ).style;
    // 尾音落在最后一个字上，唱它时有光晕和轻微放大。
    final holds = {_starts[_starts.length > 1 ? _starts.length - 2 : 0]};
    return LargeTitleScaffold(
      title: l10n.wordHighlight,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverToBoxAdapter(
            child: SettingsCard(
              children: [
                SettingRowView(
                  row: ToggleSetting(
                    'wordHighlight',
                    label: l10n.wordHighlight,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
          sliver: SliverAnimatedOpacity(
            opacity: on ? 1 : .4,
            duration: Motion.of(context, Motion.medium),
            curve: Curves.easeOutCubic,
            sliver: SliverIgnorePointer(
              ignoring: !on,
              sliver: SliverList.separated(
                itemCount: WordEffect.values.length,
                separatorBuilder: (_, _) => const SizedBox(height: 20),
                itemBuilder: (context, i) {
                  final effect = WordEffect.values[i];
                  return _EffectOption(
                    label: settingValueLabel(l10n, WordEffect.key, effect.name),
                    detail: _detail(l10n, effect),
                    selected: effect == current,
                    onTap: () => settings.set(WordEffect.key, effect.name),
                    preview: _EffectPreview(
                      style: style,
                      effect: effect,
                      text: _text,
                      sweep: _sweep,
                      holds: holds,
                      line: _line,
                      playing: on && effect == current,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _detail(AppLocalizations l10n, WordEffect e) => switch (e) {
    WordEffect.flow => l10n.wordEffectFlowDetail,
    WordEffect.ink => l10n.wordEffectInkDetail,
    WordEffect.aurora => l10n.wordEffectAuroraDetail,
    WordEffect.rise => l10n.wordEffectRiseDetail,
    WordEffect.spotlight => l10n.wordEffectSpotlightDetail,
    WordEffect.tracer => l10n.wordEffectTracerDetail,
  };
}

/// 一个效果：预览块，下方名字、一句说明和选中标记。
class _EffectOption extends StatelessWidget {
  const _EffectOption({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
    required this.preview,
  });

  final String label, detail;
  final bool selected;
  final VoidCallback onTap;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              // 发丝线描边：浅色画面不和页面底色糊在一起。
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: c.line),
              ),
              child: AspectRatio(
                aspectRatio: _EffectPreview.width / _EffectPreview.height,
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: _EffectPreview.width,
                    height: _EffectPreview.height,
                    child: preview,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 0, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: rowTitleStyle.copyWith(
                          color: c.fg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          detail,
                          style: TextStyle(fontSize: 13, color: c.fg2),
                        ),
                      ),
                    ],
                  ),
                ),
                SelectMark(selected: selected),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 按手机宽度（360）渲染的一行当前歌词：当前样式自带的画面 + 按 [effect] 逐字点亮。
class _EffectPreview extends StatelessWidget {
  const _EffectPreview({
    required this.style,
    required this.effect,
    required this.text,
    required this.sweep,
    required this.holds,
    required this.line,
    required this.playing,
  });

  static const width = 360.0, height = 150.0;

  final LyricsStyle style;
  final WordEffect effect;
  final String text;
  final ValueListenable<double> sweep;
  final Set<int> holds;
  final ValueListenable<int> line;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    final hue = CoverTint.of(context);
    final fontSize = SettingsScope.of(context).number('lyricsSize');
    final cover =
        context
            .dependOnInheritedWidgetOfExactType<PlayerScope>()
            ?.notifier
            ?.track
            ?.cover ??
        const CoverArt(0);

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
          playing: playing,
        ),
      );
      surface = look.surface(colors, hue);
    }

    final row = style.rowExtent(fontSize);
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: backdrop),
        Positioned(
          left: 0,
          right: 0,
          top: (height - row) / 2,
          height: row,
          child: IgnorePointer(
            child: Padding(
              padding: style.padding,
              child: style.buildLine(
                context,
                LyricLineState(
                  text: text,
                  index: 0,
                  offset: 0,
                  fontSize: fontSize,
                  surface: surface,
                  sweep: sweep,
                  effect: effect,
                  holds: holds,
                  singleLine: true,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
