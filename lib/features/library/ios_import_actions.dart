import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'ios_library_model.dart';

Future<void> importIosMusic(
  BuildContext context, {
  bool folder = false,
  IosLibraryModel? library,
}) async {
  final model =
      library ??
      context.getInheritedWidgetOfExactType<IosLibraryScope>()?.notifier;
  if (model == null || model.importing) return;
  try {
    final count = await model.importAudio(folder: folder);
    if (context.mounted && count != null) {
      showEchoToast(
        context,
        count == 0 && folder
            ? context.l10n.iosNoNewFiles
            : context.l10n.iosImportCount(count),
      );
    }
  } on Exception catch (error) {
    if (!context.mounted) return;
    final l = context.l10n;
    showEchoToast(
      context,
      error is PlatformException && error.code == 'iosImportLimit'
          ? l.iosImportLimit
          : l.iosAudioFilesError,
    );
  }
}

/// Files only grants access to the selection. Show the copy semantics before
/// import and use one shared busy state while the native picker is open.
class IosImportActions extends StatelessWidget {
  const IosImportActions({
    super.key,
    required this.library,
    this.compact = false,
  });

  final IosLibraryModel library;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final busy = library.importing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonalIcon(
          onPressed: busy
              ? null
              : () => importIosMusic(context, library: library),
          icon: const Icon(Icons.file_open_outlined),
          label: Text(l.iosImportAudio, textAlign: TextAlign.center),
        ),
        if (!compact)
          TextButton.icon(
            onPressed: busy
                ? null
                : () => importIosMusic(context, library: library, folder: true),
            icon: const Icon(Icons.folder_open_rounded),
            label: Text(l.iosImportFolder),
          ),
        if (busy) const LinearProgressIndicator(),
      ],
    );
  }
}
