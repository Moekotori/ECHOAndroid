import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../l10n/localization.dart';

/// Keep the proposed time selected so typing a name replaces it in one step.
/// A failed write leaves the draft in place for a retry.
Future<bool> showMomentNameDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required Future<void> Function(String) save,
}) async =>
    await showEchoDialog<bool>(
      context: context,
      builder: (_) => _NameDialog(title: title, initial: initial, save: save),
    ) ??
    false;

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.save,
  });

  final String title, initial;
  final Future<void> Function(String) save;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = context.l10n.momentNameRequired);
      _focus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save(name);
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        Navigator.pop(context, true);
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route, true);
      }
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = context.l10n.libraryActionFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: TextFormField(
        controller: _name,
        focusNode: _focus,
        autofocus: true,
        enabled: !_busy,
        maxLength: 100,
        decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(context.l10n.save),
        ),
      ],
    ),
  );
}
