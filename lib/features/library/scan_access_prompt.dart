import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';

/// Recovery after the user requested a scan and Android denied audio access.
/// Directory grants are independent of the device-wide permission.
class ScanAccessPrompt extends StatefulWidget {
  const ScanAccessPrompt({
    super.key,
    required this.library,
    required this.needsSettings,
    required this.retry,
    this.onFolderAdded,
  });

  final LocalMusicLibrary library;
  final bool? needsSettings;
  final Future<void> Function() retry;
  final VoidCallback? onFolderAdded;

  @override
  State<ScanAccessPrompt> createState() => _ScanAccessPromptState();
}

class _ScanAccessPromptState extends State<ScanAccessPrompt> {
  bool _choosing = false;
  AppLifecycleListener? _return;

  @override
  void dispose() {
    _return?.dispose();
    super.dispose();
  }

  Future<void> _openSettings() async {
    if (_return != null || _choosing) return;
    _return = AppLifecycleListener(onResume: _resume);
    try {
      await const AppPermissions().openSettings();
    } on Exception {
      _return?.dispose();
      _return = null;
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }

  Future<void> _resume() async {
    _return?.dispose();
    _return = null;
    final library = widget.library;
    try {
      if (await library.hasAudioAccess() &&
          mounted &&
          identical(widget.library, library)) {
        await widget.retry();
      }
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }

  Future<void> _chooseFolder() async {
    if (_choosing) return;
    setState(() => _choosing = true);
    final l = context.l10n;
    final library = widget.library;
    const settings = LocalImportSettings();
    try {
      final chosen = await settings.select(null);
      if (chosen == null || !mounted || !identical(widget.library, library)) {
        return;
      }
      // Match Settings → Library: register with the returned defaults, then
      // scan exactly this folder. No MediaStore scan or audio permission.
      await settings.confirm(chosen.token, chosen.rules);
      if (mounted) widget.onFolderAdded?.call();
      await library.startScan(folderId: chosen.id);
    } on PlatformException catch (error) {
      if (!mounted) return;
      showEchoToast(context, switch (error.code) {
        'folderLimit' => l.scanFolderLimit,
        'unsupportedFolder' => l.scanInvalidFolder,
        'folderPermission' => l.libraryFolderNoAccess,
        _ => l.libraryActionFailed,
      });
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = widget.needsSettings == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          settings ? l.scanAccessSettingsScope : l.scanAccessScope,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: EchoColors.of(context).fg2,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              onPressed: _choosing
                  ? null
                  : settings
                  ? _openSettings
                  : widget.retry,
              child: Text(
                settings ? l.grantMusicInSettings : l.allowPhoneMusic,
              ),
            ),
            TextButton(
              onPressed: _choosing ? null : _chooseFolder,
              child: Text(l.scanOneFolder),
            ),
            if (widget.needsSettings == null)
              TextButton(
                onPressed: _choosing ? null : _openSettings,
                child: Text(l.openAppPermissionSettings),
              ),
          ],
        ),
      ],
    );
  }
}
