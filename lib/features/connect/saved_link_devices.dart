import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';

/// 记住连过的电脑：地址、名称、角色和设备 ID 存在设置里，配对凭据存在 Keystore / 钥匙串。
/// 最近一次连上的排第一，下次启动按它自动续连；显式断开后停止续连，再次连上时恢复。
class SavedLinkDevices {
  const SavedLinkDevices(
    this.settings, {
    this.credentials = const EchoLinkPlatform(),
  });
  final SettingsController settings;
  final LinkCredentialStore credentials;
  static const _key = 'linkSavedDevices';
  static const _autoReconnect = 'linkAutoReconnect';

  SavedLinkDevice? get reconnectTarget =>
      settings.flag(_autoReconnect) ? entries.firstOrNull : null;

  void stopAutoReconnect() => settings.set(_autoReconnect, false);

  List<SavedLinkDevice> get entries {
    try {
      final values = jsonDecode(settings.text(_key)) as List;
      return values
          .cast<Map<String, dynamic>>()
          .map(SavedLinkDevice.fromJson)
          .toList();
    } on Object {
      return [];
    }
  }

  void remember(CompanionSession session) {
    final device = session.currentDevice;
    if (device == null || session.credentialSaveFailed) return;
    final entry = SavedLinkDevice(
      session.target.origin,
      device.name,
      device.role,
      device.authorization != LinkAuthorization.direct,
      deviceId: device.id,
    );
    // 同一台电脑换过地址又重新配对时，旧地址那条和它的凭据一起清掉。
    bool same(SavedLinkDevice item) =>
        item.origin == entry.origin ||
        (entry.deviceId != null && item.deviceId == entry.deviceId);
    for (final stale in entries) {
      if (stale.origin != entry.origin && same(stale) && stale.paired) {
        credentials.remove(stale.origin).ignore();
      }
    }
    final saved = [entry, ...entries.where((item) => !same(item))].take(24);
    settings.setAll({
      _key: jsonEncode(saved.map((item) => item.toJson()).toList()),
      _autoReconnect: true,
    });
  }

  /// 电脑换了地址（路由器重新分配 IP）：记录和配对凭据一起搬到新地址，不用重新配对。
  /// 读不到旧凭据时返回 null，交给正常的配对流程。
  Future<SavedLinkDevice?> move(
    SavedLinkDevice entry,
    CompanionSession verified, {
    required bool Function() current,
  }) async {
    final origin = verified.target.origin;
    if (verified.target.previousOrigin != entry.origin ||
        verified.currentDevice?.id != entry.deviceId ||
        verified.currentDevice?.role != entry.role ||
        verified.target.useSavedCredential != entry.paired) {
      return null;
    }
    if (entry.origin == origin) return entry;
    // 换设备、忘记电脑或新地址已被占用时，保留原有记录和授权。
    bool canMove() {
      if (!current()) return false;
      final devices = entries;
      return !devices.any((item) => item.origin == origin) &&
          devices.any(
            (item) =>
                item.origin == entry.origin &&
                item.deviceId == entry.deviceId &&
                item.role == entry.role,
          );
    }

    if (!canMove() || !await verified.commitRelocation(canMove) || !canMove()) {
      return null;
    }
    final next = SavedLinkDevice(
      origin,
      entry.name,
      entry.role,
      entry.paired,
      deviceId: entry.deviceId,
    );
    settings.set(
      _key,
      jsonEncode([
        for (final item in entries)
          if (item.origin == entry.origin) next.toJson() else item.toJson(),
      ]),
    );
    if (entry.paired) {
      // 新记录已生效。旧地址清理失败也不退回已迁走的地址。
      credentials.remove(entry.origin).ignore();
    }
    return next;
  }

  Future<void> forget(SavedLinkDevice entry) async {
    if (entry.paired) await credentials.remove(entry.origin);
    settings.set(
      _key,
      jsonEncode(
        entries
            .where((item) => item.origin != entry.origin)
            .map((item) => item.toJson())
            .toList(),
      ),
    );
  }
}

class SavedLinkDevice {
  const SavedLinkDevice(
    this.origin,
    this.name,
    this.role,
    this.paired, {
    this.deviceId,
  });
  factory SavedLinkDevice.fromJson(Map<String, dynamic> json) =>
      SavedLinkDevice(
        LinkTarget.parse(json['origin'] as String).origin,
        json['name'] as String,
        LinkRole.values.byName(json['role'] as String),
        json['paired'] == true,
        deviceId: json['deviceId'] as String?,
      );
  final Uri origin;
  final String name;
  final LinkRole role;
  final bool paired;
  final String? deviceId;

  LinkTarget get target =>
      paired ? LinkTarget.saved(origin) : LinkTarget.discovered(origin, role);

  Map<String, Object> toJson() => {
    'origin': origin.toString(),
    'name': name,
    'role': role.name,
    'paired': paired,
    'deviceId': ?deviceId,
  };
}

class LinkDeviceRow extends StatelessWidget {
  const LinkDeviceRow({
    super.key,
    required this.name,
    required this.origin,
    required this.role,
    this.onTap,
    this.onRemove,
    this.pairRequired = false,
  });

  final String name;
  final Uri origin;
  final LinkRole role;
  final VoidCallback? onTap, onRemove;
  final bool pairRequired;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      role == LinkRole.libraryOnly
          ? Icons.library_music_outlined
          : Icons.computer,
    ),
    title: Text(name),
    subtitle: Text(
      [
        origin.authority,
        if (role == LinkRole.libraryOnly) context.l10n.linkReadOnlyLibrary,
        if (pairRequired) context.l10n.linkPairRequired,
      ].join(' · '),
    ),
    onTap: onTap,
    trailing: onRemove == null
        ? null
        : IconButton(
            onPressed: onRemove,
            tooltip: context.l10n.remove,
            icon: const Icon(Icons.close),
          ),
  );
}
