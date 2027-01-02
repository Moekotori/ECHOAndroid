import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../connect/connected_device.dart';
import '../connect/remote_controller.dart';
import 'lyric_tool_dialog.dart';
import 'lyrics_export.dart';

Future<bool> showLyricsExport(
  BuildContext context, {
  required String id,
  required String title,
  required LyricsExport document,
  LocalMusicLibrary? library,
}) async {
  final remote = context
      .getInheritedWidgetOfExactType<ConnectedDevice>()
      ?.controller;
  return await showEchoDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _Export(id, title, document, library, remote),
      ) ??
      false;
}

enum _Target { file, tags, pc }

class _Export extends StatefulWidget {
  const _Export(this.id, this.title, this.document, this.library, this.remote);
  final String id, title;
  final LyricsExport document;
  final LocalMusicLibrary? library;
  final RemoteController? remote;
  @override
  State<_Export> createState() => _ExportState();
}

class _ExportState extends State<_Export> {
  late final session = widget.remote?.companion;
  late final device = widget.remote?.connectedDevice;
  final abort = Completer<void>();
  late LyricsFormat format = widget.document.source.any((line) => line.hasWords)
      ? LyricsFormat.enhanced
      : LyricsFormat.plain;
  _Target? busy;
  bool failed = false;
  bool get current =>
      session != null &&
      device?.canUploadLyrics == true &&
      identical(session, widget.remote?.companion) &&
      widget.remote?.connectedDevice?.id == device?.id;
  @override
  void dispose() {
    if (!abort.isCompleted) abort.complete();
    super.dispose();
  }

  Future<void> _save(_Target target) async {
    if (busy != null) return;
    final l = context.l10n;
    if (target == _Target.tags) {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.lyricsExportTag),
          content: Text('${widget.title}\n\n${l.lyricsExportTagWarning}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.lyricsExportTag),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      busy = target;
      failed = false;
    });
    try {
      final text = widget.document.encode(format);
      if (text.trim().isEmpty) throw const FormatException();
      final name = LyricsExport.fileName(widget.title, format);
      switch (target) {
        case _Target.file:
          if (!await const LocalLibraryFiles().exportTrackLyrics(name, text)) {
            return;
          }
        case _Target.tags:
          await widget.library!.saveTrackTags(widget.id, lyrics: text);
        case _Target.pc:
          if (!current) throw const FormatException();
          await session!.transfers.uploadLyrics(
            name,
            text,
            cancel: abort.future,
          );
          if (!current) throw const FormatException();
      }
      if (!mounted) return;
      showEchoToast(context, l.lyricsExportComplete);
      Navigator.pop(context, target == _Target.tags);
    } on Exception {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final timed = widget.document.source.any((line) => !line.at.isNegative);
    final words = widget.document.source.any((line) => line.hasWords);
    Widget option(LyricsFormat f, String title) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      trailing: Icon(
        format == f ? Icons.check_circle_rounded : Icons.circle_outlined,
        size: 20,
      ),
      selected: format == f,
      onTap: busy == null ? () => setState(() => format = f) : null,
    );
    Widget action(_Target t, IconData icon, String title) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      onTap: busy == null ? () => _save(t) : null,
    );
    return PopScope(
      canPop: busy == null || busy == _Target.pc,
      child: LyricToolDialog(
        icon: Icons.ios_share_rounded,
        title: l.lyricsExportTitle,
        subtitle: widget.title,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.lyricsExportNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            option(
              LyricsFormat.plain,
              timed ? l.lyricsNormalName : l.lyricsNoTiming,
            ),
            if (words) option(LyricsFormat.enhanced, l.lyricsEnhancedName),
            if (timed) option(LyricsFormat.ttml, 'TTML'),
            option(LyricsFormat.echo, 'ECHO JSON'),
            const Divider(),
            action(_Target.file, Icons.save_alt_rounded, l.lyricsExportFile),
            if (widget.library != null && !widget.id.contains('#cue:'))
              action(_Target.tags, Icons.edit_outlined, l.lyricsExportTag),
            if (current)
              action(
                _Target.pc,
                Icons.computer_rounded,
                l.lyricsExportPc(device!.name),
              ),
            if (busy != null) const LinearProgressIndicator(),
            if (busy == _Target.pc) Text(l.lyricsExportWaiting),
            if (failed)
              Text(
                l.lyricsExportFailure,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: busy == null || busy == _Target.pc
                ? () => Navigator.pop(context)
                : null,
            child: Text(l.cancel),
          ),
        ],
      ),
    );
  }
}
