import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/choice_sheet.dart';
import '../../../design/colors.dart';
import '../../../design/echo_haptics.dart';
import '../../../design/glass.dart';
import '../../../design/motion.dart';
import '../../../design/swap.dart';
import '../../../l10n/localization.dart';
import 'dsp_controls.dart';
import 'dsp_modules.dart';
import 'dsp_response_graph.dart';

class DspWorkbench extends StatefulWidget {
  const DspWorkbench({
    super.key,
    required this.state,
    required this.showModules,
    this.onEdit,
  });

  final LinkDspState state;
  final bool showModules;
  final ValueChanged<LinkDspChange>? onEdit;

  @override
  State<DspWorkbench> createState() => _DspWorkbenchState();
}

class _DspWorkbenchState extends State<DspWorkbench> {
  int? _selected;

  LinkDspState get state => widget.state;

  void _select(int index) {
    if (index == _selected) return;
    EchoHaptics.selectionClick(context);
    setState(() => _selected = index);
  }

  ValueChanged<T>? _write<T>(LinkDspAction action, {int? band}) {
    final edit = widget.onEdit;
    return edit == null
        ? null
        : (value) => edit(LinkDspChange(action, value, band: band));
  }

  String _bandName(AppLocalizations l10n, int index) =>
      '${l10n.pcDspBand} ${(index + 1).toString().padLeft(2, '0')}';

  String _filterName(AppLocalizations l10n, String value) => switch (value) {
    'peaking' => l10n.pcDspPeak,
    'lowShelf' => l10n.pcDspLowShelf,
    'highShelf' => l10n.pcDspHighShelf,
    'lowPass' => l10n.pcDspLowPass,
    'highPass' => l10n.pcDspHighPass,
    'notch' => l10n.pcDspNotch,
    _ => value,
  };

  Future<void> _pickBand(int selected) async {
    final l10n = context.l10n;
    final choice = await showChoiceSheet(
      context,
      title: l10n.pcDspBand,
      selected: '$selected',
      options: [
        for (var index = 0; index < state.bands.length; index++)
          (
            '$index',
            '${dspFrequency(state.bands[index].frequencyHz)} · ${dspDb(state.bands[index].gainDb)}',
          ),
      ],
      optionLabel: (index) => _bandName(l10n, int.parse(index)),
    );
    if (mounted && choice != null) _select(int.parse(choice));
  }

  Widget _pcChoices(
    String title,
    List<LinkDspChoice> choices,
    String? selected,
    LinkDspAction action,
  ) {
    final byId = {for (final choice in choices) choice.id: choice.name};
    return DspSettingRow(
      title: title,
      trailing: DspChoiceValue(byId[selected] ?? context.l10n.pcDspCustom),
      onTap: widget.onEdit == null
          ? null
          : () async {
              final choice = await showChoiceSheet(
                context,
                title: title,
                options: [for (final item in choices) (item.id, null)],
                selected: selected ?? '',
                optionLabel: (id) => byId[id] ?? id,
              );
              if (mounted && choice != null && choice != selected) {
                _write<String>(action)?.call(choice);
              }
            },
    );
  }

  Widget _bandControls(int index, LinkDspBand band) {
    final l10n = context.l10n;
    return Column(
      key: ValueKey(index),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: l10n.pcDspPreviousBand,
              onPressed: index > 0 ? () => _select(index - 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: TextButton(
                onPressed: () => _pickBand(index),
                child: Wrap(
                  spacing: 9,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.center,
                  children: [
                    Text(_bandName(l10n, index)),
                    Text(dspFrequency(band.frequencyHz), style: dspReadout),
                    const Icon(Icons.expand_more_rounded, size: 16),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.pcDspNextBand,
              onPressed: index + 1 < state.bands.length
                  ? () => _select(index + 1)
                  : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        DspSwitchRow(
          l10n.pcDspBandEnabled,
          band.enabled,
          _write(LinkDspAction.bandEnabled, band: index),
        ),
        DspSettingRow(
          title: l10n.pcDspFilter,
          trailing: DspChoiceValue(_filterName(l10n, band.filterType)),
          onTap: widget.onEdit == null
              ? null
              : () async {
                  final picked = await showChoiceSheet(
                    context,
                    title: l10n.pcDspFilter,
                    selected: band.filterType,
                    options: const [
                      ('peaking', null),
                      ('lowShelf', null),
                      ('highShelf', null),
                      ('lowPass', null),
                      ('highPass', null),
                      ('notch', null),
                    ],
                    optionLabel: (id) => _filterName(l10n, id),
                  );
                  if (mounted && picked != null && picked != band.filterType) {
                    _write<String>(
                      LinkDspAction.bandFilter,
                      band: index,
                    )?.call(picked);
                  }
                },
        ),
        if (band.hasGain)
          DspSlider(
            label: l10n.pcDspGain,
            value: band.gainDb,
            min: -24,
            max: 12,
            format: dspDb,
            onCommit: _write(LinkDspAction.bandGain, band: index),
          ),
        DspSlider(
          label: l10n.pcDspFrequency,
          value: band.frequencyHz,
          min: 20,
          max: 20000,
          step: 1,
          logarithmic: true,
          format: dspFrequency,
          onCommit: _write(LinkDspAction.bandFrequency, band: index),
        ),
        DspSlider(
          label: l10n.pcDspBandwidth,
          value: band.q,
          min: .1,
          max: band.filterType == 'notch' ? 24 : 12,
          step: .01,
          logarithmic: true,
          format: (value) => value.toStringAsFixed(2),
          onCommit: _write(LinkDspAction.bandQ, band: index),
        ),
      ],
    );
  }

  Widget _levels(AppLocalizations l10n) => _Section(
    title: l10n.pcDspLevels,
    children: [
      if (state.bands.isNotEmpty)
        DspSlider(
          label: l10n.pcDspPreamp,
          value: state.preampDb,
          min: -12,
          max: 6,
          format: dspDb,
          onCommit: _write(LinkDspAction.preamp),
        ),
      DspSlider(
        label: l10n.pcDspHeadroom,
        value: state.headroomDb,
        min: state.headroomDb < -12 ? -120 : -12,
        max: 12,
        format: dspDb,
        onCommit: _write(LinkDspAction.headroom),
      ),
      DspSwitchRow(
        l10n.pcDspLimiter,
        state.limiterEnabled,
        _write(LinkDspAction.limiter),
      ),
      // 打开限幅器时它的两项设置展开，关掉时收起。
      ExpandReveal(
        open: state.limiterEnabled,
        child: Column(
          children: [
            DspSlider(
              label: l10n.pcDspCeiling,
              value: state.limiterCeilingDb ?? -1,
              min: -6,
              max: -.1,
              automatic: state.limiterCeilingDb == null,
              format: (v) => '${v.toStringAsFixed(1)} dBTP',
              onCommit: _write(LinkDspAction.limiterCeiling),
            ),
            ExpandReveal(
              open: state.limiterCeilingDb != null,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: widget.onEdit == null
                      ? null
                      : () => _write<double?>(
                          LinkDspAction.limiterCeiling,
                        )?.call(null),
                  child: Text(l10n.pcDspAuto),
                ),
              ),
            ),
            DspSlider(
              label: l10n.pcDspRelease,
              value: state.limiterReleaseMs,
              min: 10,
              max: 400,
              step: 1,
              format: (v) => '${v.round()} ms',
              onCommit: _write(LinkDspAction.limiterRelease),
            ),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final index = state.bands.isEmpty
        ? -1
        : (_selected ?? state.bands.length ~/ 2).clamp(
            0,
            state.bands.length - 1,
          );
    final band = index < 0 ? null : state.bands[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showModules && state.modules.isNotEmpty)
          DspModules(
            modules: state.modules,
            pcmSrc: state.pcmSrc,
            onEdit: widget.onEdit,
          )
        else ...[
          _Scope(
            state: state,
            band: index,
            onSelect: _select,
            onBypass: state.bitPerfect || state.comparing
                ? null
                : _write(LinkDspAction.bypass),
          ),
          if (state.presets.isNotEmpty || state.scenes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Column(
                children: [
                  if (state.presets.isNotEmpty)
                    _pcChoices(
                      l10n.pcDspPresets,
                      state.presets,
                      state.activePreset,
                      LinkDspAction.preset,
                    ),
                  if (state.presets.isNotEmpty && state.scenes.isNotEmpty)
                    Divider(height: 1, color: c.line),
                  if (state.scenes.isNotEmpty)
                    _pcChoices(
                      l10n.pcDspScenes,
                      state.scenes,
                      state.activeScene,
                      LinkDspAction.listeningScene,
                    ),
                ],
              ),
            ),
          if (band != null)
            _Section(
              title: l10n.pcDspEqualizer,
              children: [
                DspSwitchRow(
                  l10n.pcDspEqEnabled,
                  state.equalizerEnabled,
                  _write(LinkDspAction.equalizer),
                ),
                Divider(height: 1, color: c.line),
                _bandControls(index, band),
              ],
            ),
          _levels(l10n),
        ],
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 9),
            child: Text(
              title,
              style: TextStyle(color: c.fg2, fontWeight: FontWeight.w600),
            ),
          ),
          GlassCard(
            radius: 18,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 2, 13, 6),
              child: Column(children: children),
            ),
          ),
        ],
      ),
    );
  }
}

class _Scope extends StatelessWidget {
  const _Scope({
    required this.state,
    required this.band,
    required this.onSelect,
    required this.onBypass,
  });

  final LinkDspState state;
  final int band;
  final ValueChanged<int> onSelect;
  final ValueChanged<bool>? onBypass;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = !state.bypassed && !state.bitPerfect && !state.comparing;
    final routeHint = switch (state.route) {
      LinkDspRoute.local when state.bitPerfect => l10n.pcDspBitPerfect,
      LinkDspRoute.local when state.comparing => l10n.pcDspComparing,
      LinkDspRoute.local => null,
      LinkDspRoute.idle => l10n.pcDspIdle,
      LinkDspRoute.direct => l10n.pcDspDirect,
      LinkDspRoute.external => l10n.pcDspExternal,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF41435D)),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF25263C), Color(0xFF181929)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 15, 15, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.pcDspResponse,
                    style: const TextStyle(
                      color: dspScopeInk,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (band >= 0)
                  Text(
                    dspFrequency(state.bands[band].frequencyHz),
                    style: dspReadout.copyWith(color: dspScopePeach),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            DspResponseGraph(state: state, band: band, onSelect: onSelect),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFF131421),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(
                  children: [
                    Expanded(
                      child: _ModeButton(
                        label: l10n.pcDspProcessed,
                        icon: Icons.graphic_eq_rounded,
                        selected: active,
                        onTap: active || onBypass == null
                            ? null
                            : () => onBypass!(false),
                      ),
                    ),
                    Expanded(
                      child: _ModeButton(
                        label: l10n.pcDspBypass,
                        icon: Icons.linear_scale_rounded,
                        selected: !active,
                        onTap: !active || onBypass == null
                            ? null
                            : () => onBypass!(true),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.speaker_rounded,
                  size: 15,
                  color: Color(0xFFA8D9CE),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    state.outputName ?? l10n.pcDspOutput,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: dspScopeInk, fontSize: 12),
                  ),
                ),
              ],
            ),
            if (routeHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 22),
                child: Text(
                  routeHint,
                  style: const TextStyle(color: dspScopeMuted, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? dspScopeLavender : dspScopeMuted;
    final duration = Motion.of(context, Motion.fast);
    // 选中底色与文字颜色渐变，不硬切。
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF33314A) : const Color(0x0033314A),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: color),
                    duration: duration,
                    builder: (_, value, _) =>
                        Icon(icon, size: 16, color: value),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: AnimatedDefaultTextStyle(
                      duration: duration,
                      // 与外层默认字体合并，只让颜色渐变。
                      style: DefaultTextStyle.of(context).style.merge(
                        TextStyle(color: color, fontWeight: FontWeight.w600),
                      ),
                      child: Text(label),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
