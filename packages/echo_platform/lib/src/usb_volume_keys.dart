import 'package:flutter/services.dart';

/// 一次音量键结果。USB 独占时音量键调的是 ECHO 的 USB 输出音量，不是系统媒体音量。
class UsbVolumeKeyEvent {
  const UsbVolumeKeyEvent({
    this.db,
    this.muted = false,
    this.locked = false,
    this.device,
  });

  /// -60 到 0 dB；[locked] 时为空。
  final double? db;
  final bool muted;

  /// 严格 bit-perfect 不改样本，音量只能在 DAC 上调。
  final bool locked;

  /// DAC 的产品名，系统没给时为空。
  final String? device;

  static UsbVolumeKeyEvent? fromMap(Object? value) {
    if (value is! Map) return null;
    return UsbVolumeKeyEvent(
      db: (value['db'] as num?)?.toDouble(),
      muted: value['muted'] == true,
      locked: value['locked'] == true,
      device: value['device'] as String?,
    );
  }
}

class UsbVolumeKeys {
  const UsbVolumeKeys();

  static const _events = EventChannel('app.echo.platform/playback/volume-keys');

  Stream<UsbVolumeKeyEvent> get events => _events
      .receiveBroadcastStream()
      .map(UsbVolumeKeyEvent.fromMap)
      .where((event) => event != null)
      .cast<UsbVolumeKeyEvent>();
}
