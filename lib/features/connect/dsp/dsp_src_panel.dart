import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/choice_sheet.dart';
import '../../../design/colors.dart';
import '../../../design/swap.dart';
import '../../../l10n/localization.dart';
import 'dsp_controls.dart';

String _rate(int? hz) {
  if (hz == null) return '—';
  final decimals = hz % 1000 == 0 ? 0 : (hz % 100 == 0 ? 1 : 2);
  return '${(hz / 1000).toStringAsFixed(decimals)} kHz';
}

String _status(AppLocalizations l10n, LinkPcmSrcStatus status) =>
    switch (status) {
      LinkPcmSrcStatus.off => l10n.pcSrcStatusOff,
      LinkPcmSrcStatus.active => l10n.pcSrcStatusActive,
      LinkPcmSrcStatus.idle => l10n.pcSrcStatusIdle,
      LinkPcmSrcStatus.unchanged => l10n.pcSrcStatusUnchanged,
      LinkPcmSrcStatus.incompatible => l10n.pcSrcStatusIncompatible,
      LinkPcmSrcStatus.bypassed => l10n.pcSrcStatusBypassed,
      LinkPcmSrcStatus.dsd => l10n.pcSrcStatusDsd,
      LinkPcmSrcStatus.direct => l10n.pcSrcStatusDirect,
      LinkPcmSrcStatus.external => l10n.pcSrcStatusExternal,
      _ => l10n.pcSrcStatusPending,
    };

String pcmSrcSummary(AppLocalizations l10n, LinkPcmSrc report) =>
    report.status == LinkPcmSrcStatus.active && report.activeHz != null
    ? '${_rate(report.inputHz)} → ${_rate(report.activeHz)}'
    : _status(l10n, report.status);

class DspSrcPanel extends StatefulWidget {
  const DspSrcPanel({
    super.key,
    required this.module,
    required this.report,
    this.onEdit,
  });

  final LinkDspModule module;
  final LinkPcmSrc report;
  final ValueChanged<LinkDspChange>? onEdit;

  @override
  State<DspSrcPanel> createState() => _DspSrcPanelState();
}

class _DspSrcPanelState extends State<DspSrcPanel> {
  bool _advanced = false;

  LinkDspControl? _control(String id) =>
      widget.module.controls.where((control) => control.id == id).firstOrNull;

  void _edit(String field, Object value) =>
      widget.onEdit?.call(LinkDspChange.module('src', field, value));

  Widget _choice(
    String title,
    String field,
    String? selected,
    List<LinkPcmChoice> choices, {
    String? selectedFallback,
    String? Function(String)? optionDetail,
  }) {
    final names = {for (final choice in choices) choice.id: choice.name};
    return DspSettingRow(
      title: title,
      trailing: DspChoiceValue(
        names[selected] ?? selectedFallback ?? selected ?? '—',
      ),
      onTap: widget.onEdit == null || choices.isEmpty
          ? null
          : () async {
              final value = await showChoiceSheet(
                context,
                title: title,
                options: [
                  for (final choice in choices)
                    (choice.id, optionDetail?.call(choice.id)),
                ],
                selected: selected ?? '',
                optionLabel: (id) => names[id] ?? id,
              );
              if (mounted && value != null && value != selected) {
                _edit(field, value);
              }
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final report = widget.report;
    final enabled = _control('enabled')?.value == true;
    final rate = _control('rate')?.value as String?;
    final compatibility = rate == 'compatibility48';
    final fir = _control('fir');
    final usesFir = fir?.value == true && !compatibility;
    final selected = enabled ? rate : 'off';
    final quality = _control('quality');
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    String? modeDetail(String id) {
      if (id == 'off') return null;
      if (id == 'compatibility48') return l10n.pcSrcCompatibility;
      final target = report.targets[id];
      if (target != null) return _rate(target);
      if (report.inputHz != null) return l10n.pcSrcStatusUnchanged;
      return switch (id) {
        'family2x' => '88.2 / 96 kHz',
        'family4x' => '176.4 / 192 kHz',
        'family8x' => '352.8 / 384 kHz',
        _ => null,
      };
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: 1, color: c.line),
          _SrcReadout(report: report),
          Divider(height: 1, color: c.line),
          _choice(l10n.pcSrcModes, 'mode', selected, [
            (id: 'off', name: l10n.pcSrcOff),
            const (id: 'compatibility48', name: '48 kHz'),
            const (id: 'family2x', name: '2×'),
            const (id: 'family4x', name: '4×'),
            const (id: 'family8x', name: '8×'),
          ], optionDetail: modeDetail),
          if (report.presets.isNotEmpty)
            _choice(
              l10n.pcSrcPreset,
              'preset',
              report.activePreset,
              report.presets,
              selectedFallback: l10n.pcDspCustom,
            ),
          if (compatibility)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                l10n.pcSrcCompatibility,
                style: TextStyle(color: c.fg2, fontSize: 12),
              ),
            )
          else if (fir != null)
            DspSettingRow(
              title: l10n.pcSrcEngine,
              trailing: DspChoiceValue(
                usesFir ? 'ECHO FIR' : l10n.pcSrcStandard,
              ),
              onTap: widget.onEdit == null
                  ? null
                  : () async {
                      final picked = await showChoiceSheet(
                        context,
                        title: l10n.pcSrcEngine,
                        options: const [('standard', null), ('fir', null)],
                        selected: usesFir ? 'fir' : 'standard',
                        optionLabel: (id) =>
                            id == 'fir' ? 'ECHO FIR' : l10n.pcSrcStandard,
                      );
                      if (mounted &&
                          picked != null &&
                          (picked == 'fir') != usesFir) {
                        _edit('fir', picked == 'fir');
                      }
                    },
            ),
          if (!usesFir && quality != null)
            _choice(l10n.pcSrcQuality, 'quality', quality.value as String?, [
              for (final option in quality.options)
                (
                  id: option.id,
                  name: switch (option.id) {
                    'transparent' => l10n.pcSrcQualityTransparent,
                    'balanced' => l10n.pcSrcQualityBalanced,
                    'lowLatency' => l10n.pcSrcQualityLowLatency,
                    _ => chinese ? option.label.zh : option.label.en,
                  },
                ),
            ]),
          if (usesFir || report.ditherModes.isNotEmpty) ...[
            Divider(height: 1, color: c.line),
            DspSettingRow(
              title: l10n.pcSrcAdvanced,
              trailing: ExpandArrow(open: _advanced, color: c.fg2, size: 20),
              onTap: () => setState(() => _advanced = !_advanced),
            ),
            ExpandReveal(
              open: _advanced,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (usesFir && report.filters.isNotEmpty) ...[
                    _choice(
                      l10n.pcSrcFirstFilter,
                      'filter1x',
                      report.filter1x,
                      report.filters,
                    ),
                    _choice(
                      l10n.pcSrcNextFilter,
                      'filterNx',
                      report.filterNx,
                      report.filters,
                    ),
                    _choice(
                      l10n.pcSrcCompute,
                      'backend',
                      report.backend,
                      const [
                        (id: 'cpu', name: 'CPU'),
                        (id: 'cuda', name: 'CUDA'),
                      ],
                    ),
                  ],
                  if (report.ditherModes.isNotEmpty) ...[
                    _choice(l10n.pcSrcDither, 'dither', report.dither, [
                      for (final mode in report.ditherModes)
                        if (mode.id == 'off')
                          (id: mode.id, name: l10n.pcSrcOff)
                        else
                          mode,
                    ]),
                    if (report.dither != 'off')
                      _choice(
                        l10n.pcSrcDitherDepth,
                        'ditherDepth',
                        report.ditherDepth,
                        const [
                          (id: '16', name: '16-bit'),
                          (id: '24', name: '24-bit'),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SrcReadout extends StatelessWidget {
  const _SrcReadout({required this.report});

  final LinkPcmSrc report;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final active = report.status == LinkPcmSrcStatus.active;
    final engine = switch (report.engine) {
      'fir' => 'ECHO FIR',
      'soxr' => 'SoXR',
      'libav' => 'Libav',
      'standard' => l10n.pcSrcStandard,
      _ => null,
    };
    final facts = [
      ?engine,
      if (report.activeBackend case final backend?) backend.toUpperCase(),
      if (report.latencyMs case final latency?)
        '${l10n.pcSrcFilterLatency} ${latency.toStringAsFixed(1)} ms',
      if (report.deviceHz != null)
        '${l10n.pcSrcDeviceRate} ${_rate(report.deviceHz)}',
      if (report.activeDitherBits case final bits?)
        '${l10n.pcSrcActiveDither} $bits-bit',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _rateBlock(c, l10n.pcSrcInput, report.inputHz)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  color: c.fg3,
                  size: 17,
                ),
              ),
              Expanded(
                child: _rateBlock(
                  c,
                  active ? l10n.pcSrcActiveRate : l10n.pcSrcTarget,
                  active ? report.activeHz : report.targetHz,
                  alignEnd: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          Text(
            _status(l10n, report.status),
            style: TextStyle(
              color: active ? c.fg : c.fg2,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (report.status == LinkPcmSrcStatus.off &&
              {
                LinkPcmSrcStatus.incompatible,
                LinkPcmSrcStatus.external,
                LinkPcmSrcStatus.direct,
              }.contains(report.capability))
            Text(
              _status(l10n, report.capability),
              style: TextStyle(color: c.fg2, fontSize: 12),
            ),
          if (active &&
              report.targetHz != null &&
              report.targetHz != report.activeHz)
            Text(
              '${l10n.pcSrcTarget} ${_rate(report.targetHz)}',
              style: TextStyle(color: c.fg2, fontSize: 12),
            ),
          if (facts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Wrap(
                spacing: 12,
                runSpacing: 2,
                children: [
                  for (final fact in facts)
                    Text(fact, style: TextStyle(color: c.fg2, fontSize: 12)),
                ],
              ),
            ),
          if (report.fallback)
            Text(
              l10n.pcSrcFallback,
              style: TextStyle(color: c.tintInk(32), fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _rateBlock(
    EchoColors c,
    String label,
    int? hz, {
    bool alignEnd = false,
  }) => Column(
    crossAxisAlignment: alignEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start,
    children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
        child: Text(
          _rate(hz),
          style: TextStyle(
            color: hz == null ? c.fg2 : c.fg,
            fontSize: 20,
            height: 1.25,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      Text(
        label,
        textAlign: alignEnd ? TextAlign.end : TextAlign.start,
        style: TextStyle(color: c.fg2, fontSize: 12),
      ),
    ],
  );
}
