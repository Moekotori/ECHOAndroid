import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/input_sheet.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'plugin_labels.dart';

Future<bool> showPluginLinkDialog(
  BuildContext context,
  PluginRuntime runtime,
) async =>
    await showEchoDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PluginLinkDialog(runtime: runtime),
    ) ==
    true;

class _PluginLinkDialog extends StatefulWidget {
  const _PluginLinkDialog({required this.runtime});

  final PluginRuntime runtime;

  @override
  State<_PluginLinkDialog> createState() => _PluginLinkDialogState();
}

class _PluginLinkDialogState extends State<_PluginLinkDialog> {
  final _url = TextEditingController();
  PluginPackagePreview? _package;
  String? _error;
  bool _busy = false;

  String _draft = '';

  @override
  void initState() {
    super.initState();
    _url.addListener(() {
      if (_draft == _url.text) return;
      setState(() {
        _draft = _url.text;
        _error = null;
      });
    });
  }

  void _editLink() {
    _url.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _url.text.length,
    );
    setState(() {
      _package = null;
      _error = null;
    });
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _preview() async {
    if (_busy) return;
    final l = context.l10n;
    final url = Uri.tryParse(_url.text.trim());
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.authority.contains('@') ||
        url.hasFragment) {
      setState(() => _error = l.pluginLinkInvalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await widget.runtime.previewPackageLink(url);
      if (mounted) setState(() => _package = preview);
    } on Exception {
      if (mounted) setState(() => _error = l.pluginLinkDownloadFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install(PluginPackagePreview package) async {
    if (_busy) return;
    final l = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.runtime.installLinkedPackage(package);
      if (mounted) Navigator.pop(context, true);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.details == 'AlreadyInstalled'
              ? l.pluginLinkAlreadyInstalled
              : l.pluginError;
        });
      }
    } on Exception {
      if (mounted) setState(() => _error = l.pluginError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final package = _package;
    final installing = _busy && package != null;
    return PopScope(
      canPop: !installing,
      child: AlertDialog(
        title: Text(l.pluginLinkInstall),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (package == null)
                TextField(
                  controller: _url,
                  enabled: !_busy,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  inputFormatters: [LengthLimitingTextInputFormatter(2048)],
                  decoration: InputDecoration(
                    labelText: l.pluginLinkUrl,
                    suffixIcon: _draft.isEmpty
                        ? IconButton(
                            tooltip: l.pasteText,
                            icon: const Icon(Icons.content_paste_rounded),
                            onPressed: _busy
                                ? null
                                : () => pasteIntoField(
                                    context,
                                    _url,
                                    pasteLimit: 2048,
                                  ),
                          )
                        : IconButton(
                            tooltip: l.clearText,
                            icon: const Icon(Icons.cancel_rounded),
                            onPressed: _busy ? null : _url.clear,
                          ),
                  ),
                  onSubmitted: (_) => _preview(),
                )
              else ...[
                Text(
                  package.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text('${package.id} · ${package.version}'),
                Text(package.host),
                if (package.requested.isNotEmpty)
                  Text(
                    [
                      l.pluginPermissions,
                      for (final grant in package.requested)
                        pluginPermissionLabel(l, grant),
                    ].join('\n'),
                  ),
                Text(l.pluginLinkPermissionsNote),
              ],
              BusyBar(busy: _busy),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: installing ? null : () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          if (package != null)
            TextButton(
              onPressed: _busy ? null : _editLink,
              child: Text(l.pluginEditLink),
            ),
          FilledButton(
            onPressed: _busy || (package == null && _draft.trim().isEmpty)
                ? null
                : package == null
                ? _preview
                : () => _install(package),
            child: Text(
              package == null ? l.pluginLinkPreview : l.updateInstall,
            ),
          ),
        ],
      ),
    );
  }
}
