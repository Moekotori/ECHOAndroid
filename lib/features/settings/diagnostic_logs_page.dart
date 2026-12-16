import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'settings_rows.dart';
import 'settings_scaffold.dart';
import 'settings_section.dart';

/// 「设置 → 关于 → 诊断日志」：打开记录、复现问题，再把记录导出成 zip 交给开发者。
///
/// 记录由原生层完成，只含播放与输出事件的枚举和数字，24 小时后自动停止。
class DiagnosticLogsPage extends StatefulWidget {
  const DiagnosticLogsPage({super.key, required this.capture});
  final DiagnosticCapture capture;

  @override
  State<DiagnosticLogsPage> createState() => _DiagnosticLogsPageState();
}

class _DiagnosticLogsPageState extends State<DiagnosticLogsPage> {
  bool _recording = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(() async => _recording = await widget.capture.enabled(), quiet: true);
  }

  /// 同一时间只做一件事；失败时提示一次，[quiet] 时不提示。
  Future<void> _run(
    Future<void> Function() action, {
    bool quiet = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on PlatformException {
      if (mounted && !quiet) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    } on MissingPluginException {
      // 这个平台没有诊断记录。
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _record(bool on) => _run(() async {
    setState(() => _recording = on);
    try {
      _recording = await widget.capture.setEnabled(on);
    } on PlatformException {
      _recording = !on;
      rethrow;
    }
  });

  void _export() => _run(() async {
    final saved = await widget.capture.export();
    if (saved && mounted) {
      showEchoToast(context, context.l10n.libraryDocumentSaved);
    }
  });

  void _clear() => _run(() async {
    await widget.capture.clear();
    _recording = false;
    if (mounted) showEchoToast(context, context.l10n.diagnosticCleared);
  });

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return LargeTitleScaffold(
      title: l10n.diagnosticLogs,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SettingsCard(
                  children: [
                    AnimatedSize(
                      duration: Motion.of(context, Motion.medium),
                      curve: Motion.emphasized,
                      alignment: Alignment.topCenter,
                      child: PressHighlight(
                        onTap: () => _record(!_recording),
                        semanticLabel: l10n.diagnosticRecord,
                        child: SettingRowBody(
                          label: l10n.diagnosticRecord,
                          sub: _recording ? l10n.diagnosticRecording : null,
                          trailing: EchoSwitch(
                            value: _recording,
                            onChanged: _record,
                            activeColor: settingsAccent(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    l10n.diagnosticPrivacy,
                    style: TextStyle(
                      fontSize: 12,
                      height: 18 / 12,
                      color: c.fg3,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SettingsCard(
                  children: [
                    SettingRowBody(
                      label: l10n.exportDiagnosticLogs,
                      trailing: SettingsSmallButton(
                        label: l10n.export,
                        onTap: _export,
                      ),
                    ),
                    SettingRowFrame(
                      first: false,
                      inset: 16,
                      child: PressHighlight(
                        onTap: _clear,
                        semanticLabel: l10n.diagnosticClear,
                        child: SettingRowBody(
                          label: l10n.diagnosticClear,
                          labelColor: EchoColors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
