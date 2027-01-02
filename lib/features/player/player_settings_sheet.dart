import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_switch.dart';
import '../../design/choice_sheet.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import '../balance/channel_slider.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_style_page.dart';
import 'track_clips_sheet.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_controller.dart';
import '../settings/local_audio_capabilities.dart';
import 'player_controller.dart';
import 'player_options.dart';
import 'player_sheet.dart';
import 'player_gestures.dart';
import 'playback_speed_control.dart';
import 'playback_transition.dart';
import 'play_mode_sheet.dart';
import 'signal_path_sheet.dart';
import 'track_info_sheet.dart';

typedef PlayerSheetLyrics = ({List<LyricLine> lines, bool loading});

/// 播放页右上角的「播放设置」：睡眠定时、播放过渡、播放页外观与随机方式，
/// 末尾是当前曲目的信息。均衡器在「设置 → 音效」里，不放在这里。
void showPlayerSettings(
  BuildContext context,
  PlayerOptions options, {
  required PlayerSheetLyrics Function(String trackId) readLyrics,
  bool gestures = false,
  VoidCallback? onManageLyrics,
  List<String> translationLanguages = const [],
  bool hasPronunciation = false,
}) {
  showPlayerSheet<void>(
    context,
    title: context.l10n.playbackSettings,
    builder: (context) => ListenableBuilder(
      listenable: options,
      builder: (context, _) => _Body(
        options: options,
        readLyrics: readLyrics,
        gestures: gestures,
        onManageLyrics: onManageLyrics,
        translationLanguages: translationLanguages,
        hasPronunciation: hasPronunciation,
      ),
    ),
  );
}

const _sleeps = [0, 15, 30, 60, -1];

/// 抽屉里每一行的高度：比设置页紧凑，一屏放下全部选项。
const _rowHeight = 44.0;

class _Body extends StatelessWidget {
  const _Body({
    required this.options,
    required this.readLyrics,
    required this.gestures,
    this.onManageLyrics,
    required this.translationLanguages,
    required this.hasPronunciation,
  });
  final PlayerOptions options;
  final PlayerSheetLyrics Function(String trackId) readLyrics;
  final bool gestures;
  final VoidCallback? onManageLyrics;
  final List<String> translationLanguages;
  final bool hasPronunciation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final player = PlayerScope.of(context);
    final language = s.text('lyricsTranslationLanguage');
    final languages = ['', ...translationLanguages];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (options.duo case final duo?)
          ListenableBuilder(
            listenable: duo,
            builder: (context, _) => duo.available
                ? _NavRow(
                    label: l10n.duoLyrics,
                    onTap: () {
                      Navigator.of(context).pop();
                      duo.start();
                    },
                  )
                : const SizedBox.shrink(),
          ),
        const PlaybackSpeedControl(rowHeight: _rowHeight),
        const _Divider(),
        _ChoiceRow(
          label: l10n.sleepTimer,
          choices: [
            for (final m in _sleeps)
              switch (m) {
                0 => l10n.offShort,
                -1 => l10n.endOfTrack,
                _ => l10n.minutesShort(m),
              },
          ],
          index: _sleeps.indexOf(options.sleep),
          onChanged: (i) => options.sleep = _sleeps[i],
        ),
        if (!isIosAudioHost) const _TransitionControls(includePlayPause: true),
        const _Divider(),
        if (player.track case final track? when onManageLyrics != null && !isIosAudioHost)
          _NavRow(
            label: l10n.trackClipTitle,
            onTap: () => showTrackClips(context, player, track),
          ),
        if (!player.isRadio && !player.isPodcast) ...[
          _NavRow(
            label: l10n.currentPlayMode,
            value: player.playMode.localizedLabel(l10n),
            onTap: () => showPlayModeSheet(context, player),
          ),
          if (!isIosAudioHost) _ChoiceNavRow(row: shuffleRuleSetting(l10n)),
        ],
        if (onManageLyrics case final manage?)
          _NavRow(
            label: l10n.manageTrackLyrics,
            onTap: () {
              Navigator.of(context).pop();
              manage();
            },
          ),
        if (translationLanguages.isNotEmpty)
          _ChoiceRow(
            label: l10n.lyricsTranslationLanguage,
            choices: [l10n.lyricsLanguageAutomatic, ...translationLanguages],
            index: languages.indexOf(language),
            onChanged: (i) => s.set('lyricsTranslationLanguage', languages[i]),
          ),
        if (hasPronunciation)
          _SwitchRow(
            label: l10n.lyricsPronunciation,
            value: s.flag('lyricsPronunciation'),
            onChanged: (v) => s.set('lyricsPronunciation', v),
          ),
        _SwitchRow(
          label: l10n.centerLyrics,
          value: s.flag('centerLyrics'),
          onChanged: (v) => s.set('centerLyrics', v),
        ),
        // 歌词样式有独立页面，逐个实际渲染预览。
        _ChoiceNavRow(
          row: lyricsStyleSetting(l10n),
          label: l10n.lyricsLookTitle,
          onOpen: openLyricsStylePage,
        ),
        if (gestures)
          _NavRow(
            label: l10n.playerGestures,
            onTap: () => showPlayerGestures(context),
          ),
        if (player.track case final track?) ...[
          const _Divider(),
          _NavRow(
            label: l10n.trackInfo,
            value: track.quality.spec.isEmpty
                ? track.quality.codec
                : track.quality.spec,
            onTap: () {
              final lyrics = readLyrics(track.id);
              Navigator.of(context).pop();
              showTrackInfo(
                context,
                track,
                lyrics: lyrics.lines,
                lyricsLoading: lyrics.loading,
                playback: player.isNative ? player.nativeState : null,
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Queue and player settings edit exactly the same preferences. Opening the
/// panel never writes a setting, even when the output bypasses the effects.
Future<void> showQueueTransitions(BuildContext context) =>
    showPlayerSheet<void>(
      context,
      title: context.l10n.playbackTransitions,
      builder: (_) => const _TransitionControls(),
    );

class _TransitionControls extends StatelessWidget {
  const _TransitionControls({this.includePlayPause = false});
  final bool includePlayPause;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final player = PlayerScope.of(context);
    final l10n = context.l10n;
    final transition = PlaybackTransition.of(s);
    final fade = playbackTransitionSection(l10n).rows
        .whereType<SliderSetting>()
        .firstWhere((r) => r.key == 'trackFadeSeconds');
    final reason = transitionRestriction(
      l10n,
      player,
      s,
      includePlayPause: includePlayPause,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChoiceRow(
          label: includePlayPause
              ? l10n.playbackTransitions
              : l10n.transitionChoice,
          choices: [
            for (final option in PlaybackTransition.values) option.label(l10n),
          ],
          index: transition.index,
          onChanged: (i) => PlaybackTransition.values[i].apply(s),
        ),
        if (transition == PlaybackTransition.smart && s.flag('trackFade'))
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 5),
            child: Text(
              l10n.gaplessDisablesMixAndFade,
              style: TextStyle(fontSize: 12, color: EchoColors.of(context).fg2),
            ),
          ),
        // 选中项的参数：换选项时高度平滑伸缩。
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: switch (transition) {
            PlaybackTransition.fade => _FadeLength(row: fade),
            PlaybackTransition.smart => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!outputIsExclusive(player, s))
                  const _SmartTransitionStatus(),
                _SwitchRow(
                  label: l10n.keepOutro,
                  note: l10n.keepOutroDetail,
                  value: s.flag('keepOutro'),
                  onChanged: (value) => s.set('keepOutro', value),
                ),
                _SwitchRow(
                  label: l10n.smartFadeLimit,
                  value: s.flag('trackFade'),
                  onChanged: (value) => s.set('trackFade', value),
                ),
                if (s.flag('trackFade')) _FadeLength(row: fade),
              ],
            ),
            PlaybackTransition.gapless => const SizedBox(
              width: double.infinity,
            ),
          },
        ),
        if (includePlayPause)
          _SwitchRow(
            label: l10n.playPauseFade,
            value: s.flag('playPauseFade'),
            onChanged: (v) => s.set('playPauseFade', v),
          ),
        if (reason != null)
          PressHighlight(
            semanticLabel: l10n.itemSummary(l10n.openSignalPath, reason),
            onTap: () => openCurrentSignalPath(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 22, 10),
              child: Row(
                children: [
                  Expanded(child: _Label(l10n.openSignalPath, note: reason)),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: EchoColors.of(context).fg3,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
    child: Container(height: .5, color: EchoColors.of(context).hair),
  );
}

/// 不可用时整行淡显并且不响应点按。
Widget _enabled(BuildContext context, bool enabled, Widget child) =>
    IgnorePointer(
      ignoring: !enabled,
      child: AnimatedOpacity(
        opacity: enabled ? 1 : .4,
        duration: Motion.of(context, Motion.medium),
        child: child,
      ),
    );

/// 行首标题，可带一行淡色附注（例如「未生效」）。
class _Label extends StatelessWidget {
  const _Label(this.label, {this.note});
  final String label;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 15, color: c.fg)),
        if (note case final n?)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(n, style: TextStyle(fontSize: 12, color: c.fg2)),
          ),
      ],
    );
  }
}

/// 单选一行：放得下时选项靠右排在标题同一行，和开关、箭头对齐；
/// 放不下（窄屏、长语言）时换到标题下面。选中项衬一块滑动的淡底。
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.choices,
    required this.index,
    required this.onChanged,
  });
  final String label;
  final List<String> choices;
  final int index;
  final ValueChanged<int> onChanged;

  static const _padX = 8.0;
  static const _gap = 2.0;
  static const _height = 28.0;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    // 按加粗宽度量，选中项变粗时不挤动邻居。
    final widths = [
      for (final t in choices) measure(t, _optionStyle(true)) + _padX * 2,
    ];
    final strip =
        widths.fold<double>(0, (a, b) => a + b) + _gap * (choices.length - 1);
    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth - 48;
        final labelWidth = measure(label, const TextStyle(fontSize: 15));
        final inline = labelWidth + 16 + strip <= room;
        final options = _Options(
          label: label,
          choices: choices,
          widths: widths,
          index: index,
          onChanged: onChanged,
        );
        if (inline) {
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _rowHeight),
            child: Padding(
              padding: const EdgeInsets.only(left: 24, right: 24 - _padX),
              child: Row(
                children: [
                  Expanded(child: _Label(label)),
                  options,
                ],
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: _Label(label),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24 - _padX),
                child: Align(alignment: Alignment.centerLeft, child: options),
              ),
            ],
          ),
        );
      },
    );
  }
}

TextStyle _optionStyle(bool selected) => TextStyle(
  fontSize: 14,
  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
  fontFeatures: const [FontFeature.tabularFigures()],
);

class _Options extends StatelessWidget {
  const _Options({
    required this.label,
    required this.choices,
    required this.widths,
    required this.index,
    required this.onChanged,
  });
  final String label;
  final List<String> choices;
  final List<double> widths;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final fast = Motion.of(context, Motion.fast);
    var start = 0.0;
    for (var i = 0; i < index && i < widths.length; i++) {
      start += widths[i] + _ChoiceRow._gap;
    }
    final total =
        widths.fold<double>(0, (a, b) => a + b) +
        _ChoiceRow._gap * (widths.length - 1);
    return SizedBox(
      width: total,
      height: _ChoiceRow._height,
      child: Stack(
        children: [
          if (index >= 0 && index < widths.length)
            AnimatedPositionedDirectional(
              duration: Motion.of(context, const Duration(milliseconds: 380)),
              curve: Motion.springOf(context),
              start: start,
              width: widths[index],
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: c.isDark ? .1 : .065),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          Row(
            children: [
              for (var i = 0; i < choices.length; i++) ...[
                if (i > 0) const SizedBox(width: _ChoiceRow._gap),
                Pressable(
                  scale: .94,
                  semanticLabel: '$label ${choices[i]}',
                  onTap: i == index
                      ? null
                      : () {
                          EchoHaptics.selectionClick(context);
                          onChanged(i);
                        },
                  child: SizedBox(
                    width: widths[i],
                    height: _ChoiceRow._height,
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: fast,
                        style: DefaultTextStyle.of(context).style.merge(
                          _optionStyle(
                            i == index,
                          ).copyWith(color: i == index ? c.fg : c.fg2),
                        ),
                        child: Text(choices[i], maxLines: 1),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 淡入淡出时长：属于上面的「播放过渡」，一行里放小号标题、细轨滑块和数值。
class _FadeLength extends StatelessWidget {
  const _FadeLength({required this.row});
  final SliderSetting row;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final value = s.number(row.key);
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.only(left: 24, right: 24),
        child: Row(
          children: [
            Text(row.label, style: TextStyle(fontSize: 13, color: c.fg2)),
            const SizedBox(width: 14),
            Expanded(
              child: ChannelSlider(
                value: value,
                min: row.min,
                max: row.max,
                step: (row.max - row.min) / row.divisions,
                origin: row.min,
                height: 28,
                haptics: false,
                label: row.label,
                valueText: row.format,
                onChanged: (v) => s.set(row.key, v),
              ),
            ),
            const SizedBox(width: 12),
            // 定宽，拖动时数值变化不推动滑块。
            SizedBox(
              width: 44,
              child: Text(
                row.format(value),
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一行：标题，右侧当前值和箭头。
class _NavRow extends StatelessWidget {
  const _NavRow({required this.label, required this.onTap, this.value});
  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      semanticLabel: value == null
          ? label
          : context.l10n.itemSummary(label, value!),
      onTap: onTap,
      child: SizedBox(
        height: _rowHeight,
        child: Padding(
          padding: const EdgeInsets.only(left: 24, right: 18),
          child: Row(
            children: [
              Text(label, style: TextStyle(fontSize: 15, color: c.fg)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 14, color: c.fg2),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.note,
  });
  final String label;
  final String? note;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return MergeSemantics(
      child: PressHighlight(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _rowHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                Expanded(child: _Label(label, note: note)),
                EchoSwitch(
                  value: value,
                  activeColor: c.fg,
                  compact: true,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 设置目录里的单选项：一行显示当前值，点开同一个选项弹层。
class _ChoiceNavRow extends StatelessWidget {
  const _ChoiceNavRow({required this.row, this.label, this.onOpen});
  final ChoiceSetting row;

  /// 不用设置目录里的名字时显示的标题。
  final String? label;

  /// 有独立页面时点按打开它，不弹选项层。
  final void Function(BuildContext context)? onOpen;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final l10n = context.l10n;
    final value = s.text(row.key);
    String valueLabel(String v) => settingValueLabel(l10n, row.key, v);
    final dimmed =
        (row.dim?.call(s) ?? false) || (row.dimIn?.call(context, s) ?? false);
    return _enabled(
      context,
      !dimmed,
      _NavRow(
        label: label ?? row.label,
        value: valueLabel(value),
        onTap: () async {
          if (onOpen case final open?) return open(context);
          final picked = await showChoiceSheet(
            context,
            title: row.label,
            options: row.options,
            selected: value,
            optionLabel: valueLabel,
            note: row.note,
          );
          if (picked == null || !context.mounted) return;
          if (row.onSelected case final onSelected?) {
            onSelected(context, s, picked);
          } else {
            s.set(row.key, picked);
          }
        },
      ),
    );
  }
}

class _SmartTransitionStatus extends StatelessWidget {
  const _SmartTransitionStatus();

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    if (!player.isNative) return const SizedBox.shrink();
    final state = player.nativeState;
    final l10n = context.l10n;
    final text = switch (state.smartTransitionStage) {
      LocalSmartTransitionStage.idle => null,
      LocalSmartTransitionStage.analyzing => l10n.analyzingTrack,
      LocalSmartTransitionStage.waiting ||
      LocalSmartTransitionStage.armed => l10n.waitingForTransition,
      LocalSmartTransitionStage.preparing => l10n.preparingMix,
      LocalSmartTransitionStage.mixing =>
        state.playing ? l10n.mixingTracks : l10n.waitingForTransition,
      LocalSmartTransitionStage.failed => l10n.mixFallback,
      LocalSmartTransitionStage.bypassed =>
        switch (state.smartTransitionReason) {
          'AlbumAdjacent' => l10n.albumTransitionFallback,
          'UsbExclusive' || 'BitPerfect' => l10n.outputTransitionFallback,
          'PlaybackSpeed' => l10n.smartTransitionSpeed,
          'Remote' || 'Clipped' || 'Live' => l10n.smartTransitionSource,
          'RepeatOne' ||
          'AbLoop' ||
          'SleepEndOfTrack' => l10n.smartTransitionLoop,
          'ShortTrack' => l10n.smartTransitionShort,
          'NoWindow' ||
          'WindowMissed' ||
          'StreamUnavailable' => l10n.smartTransitionWindow,
          'NotPlaying' || 'NextMissing' || 'Disabled' => null,
          _ => l10n.trackTransitionFallback,
        },
    };
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 24, 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 13, color: EchoColors.of(context).fg2),
      ),
    );
  }
}
