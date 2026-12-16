import 'package:flutter/services.dart';

/// 诊断记录：用户打开后才记录播放与输出事件（只有枚举和数字，不含歌名、路径和账号），
/// 分段限量保存，24 小时后自动停止。复用 ECHOAndroid 的 `EchoDiagnosticRecorder`。
class DiagnosticCapture {
  const DiagnosticCapture();

  static const _channel = MethodChannel('app.echo.platform/library');

  /// 是否正在记录。
  Future<bool> enabled() async =>
      await _channel.invokeMethod<bool>('diagnosticCapture') == true;

  /// 开始或停止记录，返回之后的实际状态。
  Future<bool> setEnabled(bool enabled) async =>
      await _channel.invokeMethod<bool>('setDiagnosticCapture', {
        'enabled': enabled,
      }) ==
      true;

  /// 由系统文件保存器选位置，把记录打包成 zip。用户取消时返回 false。
  Future<bool> export() async =>
      await _channel.invokeMethod<bool>('exportDiagnosticCapture') == true;

  /// 停止记录并删除已保存的分段。
  Future<void> clear() => _channel.invokeMethod<void>('clearDiagnosticCapture');
}
