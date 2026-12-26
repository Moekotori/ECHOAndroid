import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../settings/playback_dsp_settings.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import 'correction_graph.dart';
import 'correction_motion.dart';
import 'correction_response.dart';
import 'headphone_pick.dart';
import 'headphone_rows.dart';
import '../../design/glass.dart';

/// 打开某个型号的测量面板。应用了其中一份时返回 true。
Future<bool> showHeadphonePresetSheet(
  BuildContext context, {
  required HeadphoneProduct product,
}) async =>
    await showEchoSheet<bool>(
      context,
      builder: (_) => _PresetSheet(product: product),
    ) ??
    false;

class _PresetSheet extends StatefulWidget {
  const _PresetSheet({required this.product});
  final HeadphoneProduct product;

  @override
  State<_PresetSheet> createState() => _PresetSheetState();
}

class _PresetSheetState extends State<_PresetSheet>
    with SingleTickerProviderStateMixin {
  late final _motion = CorrectionMotion(this);
  int? _sel;
  bool _filters = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.reduced = Motion.reduced(context);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  void _apply(SettingsController s, HeadphonePreset preset) {
    if (s.flag('haptics')) EchoHaptics.mediumImpact(context);
    applyHeadphonePick(s, HeadphonePick.of(widget.product, preset));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final accent = settingsAccent(context);
    final product = widget.product;
    final currentId = s.text('headphonePresetId');
    final on = s.flag('headphoneOn');
    final sel = _sel ??= product.presets
        .indexWhere((p) => p.id == currentId)
        .clamp(0, product.presets.length - 1);
    final preset = product.presets[sel];
    final response =
        correctionResponseOf(preset.configuration) ?? flatCorrection;
    final effective = effectiveHeadphoneConfiguration(s);
    final currentResponse = effective == null
        ? null
        : correctionResponseOf(effective) ?? flatCorrection;
    final showGhost =
        currentResponse != null &&
        (preset.id != currentId || effective != preset.configuration);
    _motion
      ..setTarget(response, markers: correctionMarkers(preset.configuration))
      ..setGhost(showGhost ? currentResponse : null);
    final isCurrent = preset.id == currentId && on;
    final kind = headphoneKind(product.subtype);
    final curve = CorrectionCurve.parse(preset.configuration);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      child: SheetFrame(
        title: product.name,
        note: [
          product.brand,
          if (kind != null) headphoneKindLabel(l10n, kind),
          preset.source.label,
        ].join(' · '),
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CorrectionGraph(
                    motion: _motion,
                    accent: accent,
                    height: 150,
                    haptics: s.flag('haptics'),
                  ),
                  const SizedBox(height: 6),
                  _Legend(
                    accent: accent,
                    current: showGhost
                        ? l10n.hpCurrentCurve(s.text('headphone'))
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                    child: Text(
                      l10n.hpMeasurements(product.presets.length),
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                  ),
                  for (final (i, p) in product.presets.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PresetCard(
                        preset: p,
                        selected: i == sel,
                        inUse: p.id == currentId && on,
                        accent: accent,
                        onTap: () {
                          if (i == sel) return;
                          if (s.flag('haptics')) {
                            EchoHaptics.selectionClick(context);
                          }
                          setState(() => _sel = i);
                        },
                      ),
                    ),
                  if (curve != null)
                    _FilterFold(
                      curve: curve,
                      open: _filters,
                      onToggle: () => setState(() => _filters = !_filters),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                    child: Row(
                      children: [
                        Icon(Icons.verified_outlined, size: 14, color: c.fg3),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            preset.source == HeadphoneCatalogSource.opra
                                ? l10n.hpFromOpra(preset.author)
                                : l10n.hpFromAutoEq(preset.author),
                            style: TextStyle(fontSize: 12, color: c.fg3),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: _ApplyButton(
              label: isCurrent
                  ? l10n.hpInUse
                  : on
                  ? l10n.hpApply
                  : l10n.hpApplyAndEnable,
              enabled: !isCurrent,
              onTap: () => _apply(s, preset),
            ),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.accent, required this.current});
  final Color accent;
  final String? current;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(fontSize: 11.5, color: c.fg3);
    return Row(
      children: [
        Container(width: 14, height: 2, color: accent),
        const SizedBox(width: 6),
        Text(context.l10n.hpThisCurve, style: style),
        const SizedBox(width: 14),
        Flexible(
          child: AnimatedOpacity(
            opacity: current == null ? 0 : 1,
            duration: Motion.of(context, Motion.medium),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 3,
                    height: 1.5,
                    margin: const EdgeInsets.only(right: 2),
                    color: c.fg3,
                  ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    current ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.inUse,
    required this.accent,
    required this.onTap,
  });

  final HeadphonePreset preset;
  final bool selected, inUse;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final d = Motion.of(context, Motion.medium);
    return Pressable(
      scale: .98,
      onTap: onTap,
      semanticLabel: '${preset.author} ${preset.details ?? ''}',
      child: GlassCard(
        radius: 18,
        color: c.surface,
        child: AnimatedContainer(
          duration: d,
          curve: Motion.emphasized,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? accent : accent.withValues(alpha: 0),
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: d,
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? accent : c.fg3,
                    width: 1.5,
                  ),
                ),
                child: AnimatedScale(
                  scale: selected ? 1 : 0,
                  duration: d,
                  curve: Motion.springOf(context),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            preset.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: c.fg,
                            ),
                          ),
                        ),
                        if (inUse) ...[
                          const SizedBox(width: 6),
                          InUseBadge(accent: accent),
                        ],
                      ],
                    ),
                    if (preset.details case final details?
                        when details.isNotEmpty)
                      Text(
                        details,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.fg3),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${l10n.hpFilterCount(preset.filterCount)}\n'
                '${l10n.hpPreamp(formatDb(preset.preampDb))}',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: c.fg2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterFold extends StatelessWidget {
  const _FilterFold({
    required this.curve,
    required this.open,
    required this.onToggle,
  });

  final CorrectionCurve curve;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final bands = [...curve.bands]
      ..sort((a, b) => a.frequency.compareTo(b.frequency));
    final head = TextStyle(fontSize: 11.5, color: c.fg3);
    final cell = TextStyle(
      fontSize: 12.5,
      color: c.fg,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    TableRow row(List<String> cells, TextStyle style, {bool line = true}) =>
        TableRow(
          decoration: line
              ? BoxDecoration(
                  border: Border(top: BorderSide(color: c.line)),
                )
              : null,
          children: [
            for (final (i, t) in cells.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Text(
                  t,
                  textAlign: i == 0 ? TextAlign.left : TextAlign.right,
                  style: style,
                ),
              ),
          ],
        );
    return GlassCard(
      margin: const EdgeInsets.only(top: 6),
      clip: true,
      radius: 18,
      child: Column(
        children: [
          Pressable(
            scale: .99,
            onTap: onToggle,
            semanticLabel: l10n.hpFilterParams,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
              child: Row(
                children: [
                  Text(
                    l10n.hpFilterParams,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.hpFilterCount(bands.length),
                    style: TextStyle(fontSize: 13, color: c.fg3),
                  ),
                  const Spacer(),
                  AnimatedRotation(
                    turns: open ? .5 : 0,
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.emphasized,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 22,
                      color: c.fg3,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: !open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Table(
                      columnWidths: const {0: FlexColumnWidth(1.2)},
                      children: [
                        row(
                          [
                            l10n.hpColType,
                            l10n.hpColFrequency,
                            l10n.hpColGain,
                            'Q',
                          ],
                          head,
                          line: false,
                        ),
                        for (final b in bands)
                          row([
                            _typeLabel(l10n, b.type),
                            formatHz(b.frequency),
                            formatDb(b.gain),
                            b.q?.toStringAsFixed(2) ?? '—',
                          ], cell),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static String _typeLabel(AppLocalizations l10n, String type) =>
      switch (type) {
        'low_shelf' => l10n.hpLowShelf,
        'high_shelf' => l10n.hpHighShelf,
        'low_pass' => l10n.hpLowPass,
        'high_pass' => l10n.hpHighPass,
        'band_stop' => l10n.hpBandStop,
        'band_pass' => l10n.hpBandPass,
        _ => l10n.hpPeak,
      };
}

class _ApplyButton extends StatelessWidget {
  const _ApplyButton({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .97,
      onTap: enabled ? onTap : null,
      semanticLabel: label,
      child: AnimatedOpacity(
        opacity: enabled ? 1 : .4,
        duration: Motion.of(context, Motion.medium),
        child: Container(
          height: 52,
          width: double.infinity,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.fg,
            borderRadius: BorderRadius.circular(18),
          ),
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Text(
              label,
              key: ValueKey(label),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: c.bg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
