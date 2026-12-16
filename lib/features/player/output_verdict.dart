import 'package:echo_platform/echo_platform.dart';

import '../settings/output_info.dart';
import '../settings/settings_controller.dart';

/// 整页播放样式（Terminal Code、CatBot:3）共用的本机输出判定：一个英文短语和是否原样直通。
/// 投送到别的设备时由调用方自己显示目标。
({String verdict, bool pure}) outputVerdict(
  OutputInfo o,
  SettingsController s,
) {
  final pure = o.usb && (o.mode == 'Bit-Perfect' || o.dsdMode != null);
  final verdict = switch (o.dsdMode) {
    LocalDsdMode.native => 'native DSD',
    LocalDsdMode.dop => 'DoP',
    _ when pure => 'Bit-Perfect',
    _ when o.upsampled => 'upsampled ${o.pcmUpsampling!.factor}×',
    _ when s.flag('eqOn') => 'processed',
    _ when o.needsPermission => 'USB permission needed',
    _ when o.usb => 'exclusive',
    _ => 'system mixer',
  };
  return (verdict: verdict, pure: pure);
}
