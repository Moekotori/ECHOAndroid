import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/choice_sheet.dart';
import '../../../design/colors.dart';
import '../../../design/glass.dart';
import '../../../design/motion.dart';
import '../../../design/swap.dart';
import '../../../l10n/localization.dart';
import 'dsp_controls.dart';
import 'dsp_src_panel.dart';

class DspModules extends StatefulWidget {
  const DspModules({
    super.key,
    required this.modules,
    this.pcmSrc,
    this.onEdit,
  });

  final List<LinkDspModule> modules;
  final LinkPcmSrc? pcmSrc;
  final ValueChanged<LinkDspChange>? onEdit;

  @override
  State<DspModules> createState() => _DspModulesState();
}

class _DspModulesState extends State<DspModules> {
  String? _expanded;

  bool get _chinese => Localizations.localeOf(context).languageCode == 'zh';
  String _text(LinkDspLabel label) => _chinese ? label.zh : label.en;

  ValueChanged<T>? _write<T>(String module, LinkDspControl control) =>
      widget.onEdit == null
      ? null
      : (value) => widget.onEdit?.call(
          LinkDspChange.module(module, control.id, value, band: control.band),
        );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final sections = [
      (l10n.pcDspToneGroup, Icons.tune_rounded, 257.0),
      (l10n.pcDspDynamicsGroup, Icons.multiline_chart_rounded, 23.0),
      (l10n.pcDspSpaceGroup, Icons.spatial_audio_off_rounded, 166.0),
      (l10n.pcDspOutputGroup, Icons.speaker_rounded, 207.0),
    ];
    final groups = List.generate(sections.length, (_) => <LinkDspModule>[]);
    for (final module in widget.modules) {
      groups[_group(module.id)].add(module);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (label, icon, hue)) in sections.indexed)
          if (groups[index].isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.fromLTRB(3, index == 0 ? 1 : 18, 3, 8),
              child: Row(
                children: [
                  Icon(icon, size: 15, color: c.tintInk(hue)),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: c.fg2,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            GlassCard(
              radius: 19,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                child: Column(
                  children: [
                    for (final (row, module) in groups[index].indexed) ...[
                      if (row > 0) Divider(height: 1, color: c.line),
                      _module(module, c, c.tintInk(hue)),
                    ],
                  ],
                ),
              ),
            ),
          ],
      ],
    );
  }

  Widget _module(LinkDspModule module, EchoColors c, Color accent) {
    final enabled = module.controls
        .where((control) => control.id == 'enabled' && control.band == null)
        .firstOrNull;
    final controls = module.controls
        .where((control) => control != enabled)
        .toList();
    final expanded = _expanded == module.id;
    final src = module.id == 'src' ? widget.pcmSrc : null;
    final title = src == null ? _text(module.label) : context.l10n.pcSrcModule;
    final effect = module.id == 'soundEffects'
        ? controls.where((item) => item.id == 'preset').firstOrNull
        : null;
    final effectName = effect?.options
        .where((option) => option.id == effect.value)
        .firstOrNull
        ?.label;
    final detail =
        (src == null ? null : pcmSrcSummary(context.l10n, src)) ??
        module.detail ??
        (effectName != null
            ? _text(effectName)
            : effect == null
            ? null
            : context.l10n.pcDspChooseEffect);
    final canSwitch = enabled != null || effect != null;
    final on = enabled?.value == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                button: controls.isNotEmpty,
                expanded: controls.isEmpty ? null : expanded,
                child: Builder(
                  builder: (rowContext) => InkWell(
                    borderRadius: BorderRadius.circular(11),
                    onTap: controls.isEmpty
                        ? null
                        : () {
                            // 另一块正在收起时，等它收完再对齐，免得位置算早了。
                            final closing = _expanded != null && !expanded;
                            setState(
                              () => _expanded = expanded ? null : module.id,
                            );
                            if (!expanded && _expanded != null) {
                              Future.delayed(
                                closing
                                    ? Motion.of(rowContext, Motion.medium)
                                    : Duration.zero,
                              ).then((_) {
                                if (rowContext.mounted &&
                                    _expanded == module.id) {
                                  Scrollable.ensureVisible(
                                    rowContext,
                                    alignment: src == null ? 0 : .20,
                                    duration: Motion.of(
                                      rowContext,
                                      const Duration(milliseconds: 200),
                                    ),
                                    alignmentPolicy: src == null
                                        ? ScrollPositionAlignmentPolicy
                                              .keepVisibleAtStart
                                        : ScrollPositionAlignmentPolicy
                                              .explicit,
                                  );
                                }
                              });
                            }
                          },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 57),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: on || expanded ? .17 : .08,
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              _icon(module.id),
                              color: accent,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (detail != null && detail.isNotEmpty)
                                  Text(
                                    detail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.fg2,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (controls.isNotEmpty)
                            ExpandArrow(open: expanded, color: c.fg2, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (canSwitch) ...[
              const SizedBox(width: 8),
              DspPowerSwitch(
                title: title,
                value: on,
                accent: accent,
                onChanged: enabled != null
                    ? _write(module.id, enabled)
                    : widget.onEdit == null
                    ? null
                    : (_) => _choose(module.id, effect!),
              ),
            ],
          ],
        ),
        ExpandReveal(
          open: expanded,
          child: src != null
              ? DspSrcPanel(module: module, report: src, onEdit: widget.onEdit)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    children: [
                      for (final (index, control) in controls.indexed) ...[
                        if (control.bandLabel case final label?
                            when index == 0 ||
                                controls[index - 1].band != control.band)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: 12,
                                bottom: 2,
                              ),
                              child: Text(
                                _text(label),
                                style: TextStyle(
                                  color: c.fg2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        KeyedSubtree(
                          key: ValueKey((module.id, control.id, control.band)),
                          child: _control(module.id, control),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _control(String module, LinkDspControl control) {
    final label = _text(control.label);
    switch (control.type) {
      case LinkDspControlType.toggle:
        return DspSwitchRow(
          label,
          control.value == true,
          _write(module, control),
        );
      case LinkDspControlType.number:
        final range = control.range!;
        final digits = range.step >= 1 ? 0 : (range.step >= .1 ? 1 : 2);
        return DspSlider(
          label: label,
          value: (control.value as num).toDouble(),
          min: range.min,
          max: range.max,
          step: range.step,
          displayScale: range.unit == '%' ? 100 : 1,
          format: (v) => switch (range.unit) {
            '%' => '${(v * 100).round()}%',
            'dB' => dspDb(v),
            '' => v.toStringAsFixed(digits),
            final unit => '${v.toStringAsFixed(digits)} $unit',
          },
          onCommit: _write(module, control),
        );
      case LinkDspControlType.choice:
        final choices = {
          for (final option in control.options) option.id: _text(option.label),
        };
        final selected = control.value as String?;
        final commit = _write<String>(module, control);
        return DspSettingRow(
          title: label,
          trailing: DspChoiceValue(
            choices[selected] ?? selected ?? context.l10n.pcDspCustom,
          ),
          onTap: commit == null ? null : () => _choose(module, control),
        );
    }
  }

  Future<void> _choose(String module, LinkDspControl control) async {
    final choices = {
      for (final option in control.options) option.id: _text(option.label),
    };
    final selected = control.value as String?;
    final picked = await showChoiceSheet(
      context,
      title: _text(control.label),
      options: [for (final id in choices.keys) (id, null)],
      selected: selected ?? '',
      optionLabel: (id) => choices[id] ?? id,
    );
    if (mounted && picked != null && picked != selected) {
      _write<String>(module, control)?.call(picked);
    }
  }

  static int _group(String id) => switch (id) {
    'soundEffects' || 'headphone' || 'room' => 0,
    'compressor' || 'multiband' || 'deesser' => 1,
    'channelBalance' ||
    'channelMatrix' ||
    'crossfeed' ||
    'virtualStage' ||
    'stereoField' => 2,
    _ => 3,
  };

  static IconData _icon(String module) => switch (module) {
    'soundEffects' => Icons.graphic_eq_rounded,
    'headphone' || 'crossfeed' => Icons.headphones_rounded,
    'room' || 'virtualStage' => Icons.speaker_group_rounded,
    'replayGain' => Icons.volume_up_rounded,
    'src' || 'sdm' => Icons.multiline_chart_rounded,
    'listeningMode' => Icons.compare_arrows_rounded,
    'channelBalance' || 'channelMatrix' => Icons.tune_rounded,
    _ => Icons.equalizer_rounded,
  };
}
