import 'package:material_ui/material_ui.dart';

import '../l10n/localization.dart';
import 'echo_dialog.dart';

/// 编辑期间，系统返回和标签重选走同一份放弃确认。写入完毕前留在原页。
class EditScaffold extends StatefulWidget {
  const EditScaffold({
    super.key,
    required this.dirty,
    this.saving = false,
    required this.title,
    required this.body,
    required this.action,
  });

  final bool dirty, saving;
  final String title;
  final Widget body, action;

  @override
  State<EditScaffold> createState() => _EditScaffoldState();
}

class _EditScaffoldState extends State<EditScaffold> {
  bool _confirming = false;

  Future<void> _leave() async {
    if (_confirming || widget.saving || !widget.dirty) return;
    _confirming = true;
    try {
      FocusScope.of(context).unfocus();
      final l = context.l10n;
      final discard = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.tagDiscardTitle),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l.tagDiscard),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l.tagKeepEditing),
            ),
          ],
        ),
      );
      if (mounted &&
          discard == true &&
          !widget.saving &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } finally {
      _confirming = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 外壳在 padding.bottom 中预留底栏。Scaffold 已扣去键盘，剩余部分才需要留白。
    final bottom = MediaQuery.paddingOf(context).bottom;
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final gap = (bottom - inset).clamp(0.0, bottom);
    return PopScope<Object?>(
      canPop: !widget.dirty && !widget.saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.saving,
          title: Text(widget.title),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: AbsorbPointer(
                  absorbing: widget.saving,
                  child: ExcludeFocus(
                    excluding: widget.saving,
                    child: widget.body,
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, gap + 12),
                child: widget.action,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
