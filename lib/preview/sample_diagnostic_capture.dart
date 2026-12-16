import 'package:echo_platform/echo_platform.dart';

final sampleDiagnosticCapture = SampleDiagnosticCapture();

/// 样例模式的诊断记录：只在内存里记住开关，导出和清除当作成功。
class SampleDiagnosticCapture implements DiagnosticCapture {
  bool _on = false;

  @override
  Future<bool> enabled() async => _on;

  @override
  Future<bool> setEnabled(bool enabled) async => _on = enabled;

  @override
  Future<bool> export() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return true;
  }

  @override
  Future<void> clear() async => _on = false;
}
