import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../l10n/localization.dart';
import 'lyric_tool_dialog.dart';
import 'lyrics_alignment.dart';
import 'lyrics_edit.dart';

Future<bool> showLyricsAlignment(
  BuildContext context, {
  required String trackId,
  required String title,
  required bool Function() current,
  required Listenable? changes,
  required LyricsEdit draft,
  int? expectedOffset,
}) async {
  if (!current()) return false;
  return await showEchoDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AlignmentDialog(
          trackId,
          title,
          current,
          changes,
          draft,
          expectedOffset,
        ),
      ) ??
      false;
}

class _AlignmentDialog extends StatefulWidget {
  const _AlignmentDialog(
    this.id,
    this.title,
    this.current,
    this.changes,
    this.draft,
    this.expectedOffset,
  );
  final String id, title;
  final bool Function() current;
  final Listenable? changes;
  final LyricsEdit draft;
  final int? expectedOffset;

  @override
  State<_AlignmentDialog> createState() => _AlignmentState();
}

class _AlignmentState extends State<_AlignmentDialog> {
  static const files = LocalLibraryFiles();
  String? status, error, pending;
  bool saving = false, changed = false;
  AlignedDocument? result;
  late final source = LyricsAlignment(widget.draft);
  late bool calibrate = source.hasWords && !source.incomplete;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_checkTrack);
    _checkTrack();
    _load();
  }

  void _checkTrack() {
    if (!changed && !widget.current() && !saving) {
      setState(() => changed = true);
      _stop();
    }
  }

  void _stop() {
    final request = pending;
    pending = null;
    if (request != null) {
      unawaited(files.cancelLyricAlignment(request).catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_checkTrack);
    _stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      status = await files.lyricAlignmentStatus() ?? 'unsupported';
    } on Exception {
      status = 'unsupported';
    }
    if (mounted) setState(() {});
  }

  Future<void> _run() async {
    if (!widget.current() || changed || pending != null || saving) return;
    final preview = result;
    if (preview != null) {
      setState(() {
        saving = true;
        error = null;
      });
      try {
        await files.saveLyricsSelection(
          widget.id,
          preview.json,
          'Lyrics.json',
          edited: true,
          aligned: true,
          expectedOffset: widget.expectedOffset,
        );
        if (mounted) Navigator.pop(context, true);
      } on Exception {
        if (mounted) {
          setState(() {
            saving = false;
            error = 'save';
          });
        }
      }
      return;
    }
    final request = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      pending = request;
      error = null;
    });
    try {
      final alignment = LyricsAlignment(widget.draft);
      final times = await files.alignLyrics(
        widget.id,
        request,
        alignment.input,
        download: status == 'download',
      );
      if (!mounted || changed || !widget.current() || pending != request) {
        return;
      }
      result = alignment.merge(times, calibrate: calibrate);
    } on PlatformException catch (e) {
      error = e.code;
    } on FormatException catch (e) {
      error = e.message;
    } on Exception {
      error = 'failed';
    } finally {
      if (mounted && pending == request) setState(() => pending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final preview = result;
    final busy = pending != null || status == null || saving;
    final unsupported =
        status == 'unsupported' || error == 'alignmentUnsupported';
    final message = switch (error) {
      'alignmentDownload' => l.alignDownloadFailed,
      'alignmentMismatch' => l.alignMismatch,
      'alignmentAccurate' => l.aiAccurate,
      'save' => l.lyricsEditFailed,
      null => null,
      _ => l.alignFailed,
    };
    return PopScope(
      canPop: !saving,
      child: LyricToolDialog(
        icon: preview != null ? Icons.check_rounded : Icons.graphic_eq_rounded,
        title: source.incomplete ? l.alignWords : l.aiCalibrate,
        subtitle: widget.title,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (changed)
              Text(l.alignChanged)
            else if (unsupported)
              Text(l.alignUnsupported)
            else if (busy) ...[
              const LinearProgressIndicator(),
              Text(
                saving || status == null
                    ? l.loading
                    : (status == 'download'
                          ? l.alignInstalling
                          : l.alignRunning),
              ),
            ] else ...[
              if (preview != null) ...[
                if (preview.shift case final shift?)
                  Text(l.aiShift(shift))
                else
                  Text(l.alignPreview(preview.count)),
                LyricTimingPreview(preview.preview),
              ] else ...[
                if (status == 'download') Text(l.alignDownload),
                if (source.hasWords && source.incomplete)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.aiCalibrate),
                    value: calibrate,
                    onChanged: (v) => setState(() {
                      calibrate = v;
                      error = null;
                    }),
                  ),
                if (source.incomplete) Text(l.alignInfo),
                if (calibrate ||
                    (widget.expectedOffset ?? 0) != 0 ||
                    widget.draft.calibration != null)
                  Text(l.aiCalibrationInfo),
              ],
              if (message != null)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: saving
                ? null
                : () {
                    _stop();
                    Navigator.pop(context, false);
                  },
            child: Text(l.cancel),
          ),
          if (!busy && !unsupported && !changed)
            FilledButton(
              onPressed: _run,
              child: Text(
                preview != null
                    ? l.save
                    : error != null
                    ? l.retry
                    : status == 'download'
                    ? l.alignInstall
                    : l.alignStart,
              ),
            ),
        ],
      ),
    );
  }
}
