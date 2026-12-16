import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'settings_controller.dart';

const usbSampleRates = [
  44100,
  48000,
  88200,
  96000,
  176400,
  192000,
  352800,
  384000,
];
const _dopRates = {
  '2822400': 'DSD64',
  '5644800': 'DSD128',
  '11289600': 'DSD256',
  '22579200': 'DSD512',
};

Map<String, Object?> _deviceSettings(SettingsController settings, String key) {
  try {
    final value = jsonDecode(settings.text(key));
    return value is Map<String, Object?> ? value : {};
  } on FormatException {
    return {};
  }
}

String? _deviceKey(BuildContext context) =>
    PlayerScope.of(context).nativeState.usbDeviceKey;

String usbKeepAliveDetail(BuildContext context) {
  final key = _deviceKey(context);
  final settings = SettingsScope.of(context);
  final l = context.l10n;
  if (key == null) return l.usbConnectDac;
  return switch (_deviceSettings(settings, 'usbKeepAliveByDevice')[key]) {
    true => l.usbKeepAliveOn,
    false => l.usbKeepAliveOff,
    _ => l.usbUseDefault,
  };
}

String usbDopLimitDetail(BuildContext context) {
  final key = _deviceKey(context);
  final settings = SettingsScope.of(context);
  final l = context.l10n;
  if (key == null) return l.usbConnectDac;
  final rate = _deviceSettings(settings, 'usbDopLimits')[key];
  return _dopRates['$rate'] ?? l.offShort;
}

Future<void> chooseUsbKeepAlive(BuildContext context) async {
  final key = _deviceKey(context);
  if (key == null) {
    showEchoToast(context, context.l10n.usbConnectDac);
    return;
  }
  final s = SettingsScope.read(context);
  final l = context.l10n;
  const preference = 'usbKeepAliveByDevice';
  final labels = {
    'default': l.usbUseDefault,
    'true': l.usbKeepAliveOn,
    'false': l.usbKeepAliveOff,
  };
  final choice = await showChoiceSheet(
    context,
    title: l.usbKeepAliveForDac,
    options: [for (final key in labels.keys) (key, null)],
    selected: _deviceSettings(s, preference)[key]?.toString() ?? 'default',
    optionLabel: (id) => labels[id]!,
  );
  if (!context.mounted || choice == null) return;
  _saveDeviceOption(s, preference, key, switch (choice) {
    'true' => true,
    'false' => false,
    _ => null,
  });
}

Future<void> chooseUsbDopLimit(BuildContext context) async {
  final key = _deviceKey(context);
  if (key == null) {
    showEchoToast(context, context.l10n.usbConnectDac);
    return;
  }
  final s = SettingsScope.read(context);
  final l = context.l10n;
  const preference = 'usbDopLimits';
  final choice = await showChoiceSheet(
    context,
    title: l.usbDopLimit,
    note: l.usbDopLimitDetail,
    options: [('off', null), for (final rate in _dopRates.keys) (rate, null)],
    selected: _deviceSettings(s, preference)[key]?.toString() ?? 'off',
    optionLabel: (id) => _dopRates[id] ?? l.offShort,
  );
  if (!context.mounted || choice == null) return;
  _saveDeviceOption(s, preference, key, int.tryParse(choice));
}

void _saveDeviceOption(
  SettingsController settings,
  String preference,
  String device,
  Object? value,
) {
  final entries = _deviceSettings(settings, preference)..remove(device);
  if (value != null) entries[device] = value;
  while (entries.length > 32) {
    entries.remove(entries.keys.first);
  }
  settings.set(preference, jsonEncode(entries));
}
