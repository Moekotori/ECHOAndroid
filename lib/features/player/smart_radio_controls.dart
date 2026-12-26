import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';

const _channel = MethodChannel('app.echo.platform/playback');

enum _Strategy {
  similar,
  deepCuts,
  recentlyAdded,
  night,
  headphoneTest;

  String label(AppLocalizations l10n) => switch (this) {
    similar => l10n.smartRadioSimilar,
    deepCuts => l10n.smartRadioDeepCuts,
    recentlyAdded => l10n.recentlyAdded,
    night => l10n.smartRadioNight,
    headphoneTest => l10n.smartRadioHeadphone,
  };
}

String smartRadioReason(AppLocalizations l10n, String reason) =>
    switch (reason) {
      'work' => l10n.smartRadioSameWork,
      'composer' => l10n.smartRadioSameComposer,
      'conductor' => l10n.smartRadioSameConductor,
      'performer' => l10n.smartRadioSamePerformer,
      'producer' => l10n.smartRadioSameProducer,
      'artist' => l10n.smartRadioSameArtist,
      'album' => l10n.smartRadioSameAlbum,
      'genre' => l10n.smartRadioSameGenre,
      'liked' => l10n.smartRadioFavorite,
      'unheard' => l10n.smartRadioUnheard,
      'rare' => l10n.smartRadioRare,
      'recent' => l10n.recentlyAdded,
      'night' => l10n.smartRadioNightHistory,
      'resolution' => l10n.smartRadioResolution,
      'lossless' => l10n.lossless,
      'completion' => l10n.smartRadioCompletion,
      _ => l10n.localSmartRadio,
    };

Future<void> smartRadioFeedback({
  required int index,
  required int revision,
  required String entryId,
  required bool keep,
}) => _channel.invokeMethod<void>('smartRadioFeedback', {
  'index': index,
  'revision': revision,
  'entryId': entryId,
  'keep': keep,
});

class SmartRadioControls extends StatelessWidget {
  const SmartRadioControls({
    super.key,
    required this.strategy,
    required this.locked,
  });

  final String strategy;
  final bool locked;

  Future<void> _changeStrategy(BuildContext context, _Strategy selected) async {
    final l10n = context.l10n;
    final next = await showActionSheet<_Strategy>(
      context,
      title: l10n.smartRadioStrategy,
      rows: [
        for (final item in _Strategy.values)
          (
            item,
            item == selected ? Icons.check_rounded : Icons.music_note_rounded,
            item.label(l10n),
          ),
      ],
    );
    if (next == null || next == selected || !context.mounted) return;
    await _save(context, {'strategy': next.name});
  }

  Future<void> _editRules(BuildContext context) async {
    try {
      final rules = await _channel.invokeMapMethod<String, Object?>(
        'smartRadioRules',
      );
      if (rules == null || !context.mounted) return;
      final next = await showEchoDialog<Map<String, Object?>>(
        context: context,
        builder: (_) => _RadioRulesDialog(rules: rules),
      );
      if (next != null && context.mounted) await _save(context, next);
    } on Exception {
      if (context.mounted) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  Future<void> _save(BuildContext context, Map<String, Object?> rules) async {
    try {
      await _channel.invokeMethod<void>('setSmartRadioRules', rules);
    } on Exception {
      if (context.mounted) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected =
        _Strategy.values.asNameMap()[strategy] ?? _Strategy.similar;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              onPressed: locked
                  ? null
                  : () => _changeStrategy(context, selected),
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: Text(
                selected.label(l10n),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Expanded(
            child: TextButton(
              onPressed: locked ? null : () => _editRules(context),
              child: Text(
                l10n.smartRadioRules,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadioRulesDialog extends StatefulWidget {
  const _RadioRulesDialog({required this.rules});
  final Map<String, Object?> rules;

  @override
  State<_RadioRulesDialog> createState() => _RadioRulesDialogState();
}

class _RadioRulesDialogState extends State<_RadioRulesDialog> {
  final _form = GlobalKey<FormState>();
  late final _intervals = (widget.rules['intervals'] as List).cast<Map>();
  late final _enabled = [for (final row in _intervals) row['enabled'] == true];
  late final _windows = [for (final row in _intervals) '${row['window']}'];
  late bool _strict = widget.rules['strict'] == true;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final labels = [
      l10n.smartRadioSameTrack,
      l10n.smartRadioSameArtist,
      l10n.smartRadioSameAlbum,
    ];
    return AlertDialog(
      title: Text(l10n.smartRadioRules),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          children: [
            for (var i = 0; i < labels.length; i++)
              Row(
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(labels[i]),
                      value: _enabled[i],
                      onChanged: (value) =>
                          setState(() => _enabled[i] = value == true),
                    ),
                  ),
                  SizedBox(
                    width: 72,
                    child: TextFormField(
                      initialValue: _windows[i],
                      decoration: const InputDecoration(hintText: '1–100'),
                      enabled: _enabled[i],
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (value) => _windows[i] = value,
                      validator: (value) {
                        final number = int.tryParse(value ?? '');
                        return _enabled[i] &&
                                (number == null || number < 1 || number > 100)
                            ? '1–100'
                            : null;
                      },
                    ),
                  ),
                ],
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.smartRadioStrict),
              value: _strict,
              onChanged: (value) => setState(() => _strict = value == true),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () {
            if (_form.currentState?.validate() != true) return;
            Navigator.pop(context, {
              'strategy': widget.rules['strategy'],
              'strict': _strict,
              'intervals': [
                for (var i = 0; i < _windows.length; i++)
                  {
                    'enabled': _enabled[i],
                    'window':
                        int.tryParse(_windows[i]) ?? _intervals[i]['window'],
                  },
              ],
            });
          },
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}
