import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import 'tag_change_review.dart';
import 'tag_edit_error.dart';
import 'tag_write_plan.dart';

class AlbumReplayGainPage extends StatefulWidget {
  const AlbumReplayGainPage({
    super.key,
    required this.library,
    required this.tracks,
    this.files = const LocalLibraryFiles(),
  });
  final LocalMusicLibrary library;
  final List<Track> tracks;
  final LocalLibraryFiles files;

  @override
  State<AlbumReplayGainPage> createState() => _AlbumReplayGainPageState();
}

class _AlbumReplayGainPageState extends State<AlbumReplayGainPage> {
  String? _request;
  LocalAlbumReplayGain? _analysis;
  Exception? _error;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  Future<void> _analyze() async {
    if (_request != null) return;
    final request = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      final result = await widget.files.analyzeAlbumReplayGain(
        widget.tracks.map((track) => track.id).toList(),
        request,
      );
      if (mounted) setState(() => _analysis = result);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  void dispose() {
    final request = _request;
    if (request != null) {
      unawaited(
        widget.files
            .cancelAlbumReplayGain(request)
            .onError<Exception>((_, _) {}),
      );
    }
    super.dispose();
  }

  void _review(LocalAlbumReplayGain analysis) {
    reviewDeviceTagChanges(context, widget.library, [
      for (final track in widget.tracks)
        if (analysis.tracks[track.id] case final measured?)
          (
            track: track,
            patch: {
              ...replayGainEdits(
                album: false,
                db: measured.gain,
                opus: measured.opus,
              ),
              ...replayGainEdits(
                album: true,
                db: analysis.gain,
                opus: measured.opus,
              ),
              'REPLAYGAIN_TRACK_PEAK': measured.opus
                  ? <String>[]
                  : [measured.peak.toStringAsFixed(8)],
              'REPLAYGAIN_ALBUM_PEAK': measured.opus
                  ? <String>[]
                  : [analysis.peak.toStringAsFixed(8)],
            },
          ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final analysis = _analysis;
    final error = _error;
    String gain(double db) => '${db.toStringAsFixed(2)} dB';
    return Scaffold(
      appBar: AppBar(title: Text(l.tagAlbumGainAnalyze)),
      // 分析中、失败与结果之间淡入淡出。
      body: Swap(
        child: analysis == null
            ? Center(
                key: ValueKey(_request != null ? 'busy' : 'error'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_request != null) ...[
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(l.tagAlbumGainBusy),
                      ] else if (error != null) ...[
                        Text(
                          error is PlatformException &&
                                  {
                                    'replayGainDecodeFailed',
                                    'replayGainNotLocal',
                                    'invalidArguments',
                                  }.contains(error.code)
                              ? l.tagAlbumGainFailed
                              : tagEditError(l, error),
                        ),
                        TextButton(onPressed: _analyze, child: Text(l.retry)),
                      ],
                    ],
                  ),
                ),
              )
            : ListView(
                key: const ValueKey('result'),
                children: [
                  ListTile(
                    title: Text(l.tagAlbumGain),
                    subtitle: Text(
                      '${gain(analysis.gain)} · ${l.tagAlbumPeak} ${analysis.peak.toStringAsFixed(3)}',
                    ),
                  ),
                  for (final track in widget.tracks)
                    if (analysis.tracks[track.id] case final measured?)
                      ListTile(
                        title: Text(track.title),
                        subtitle: Text(
                          '${gain(measured.gain)} · ${l.tagTrackPeak} ${measured.peak.toStringAsFixed(3)}',
                        ),
                      ),
                ],
              ),
      ),
      bottomNavigationBar: ExpandReveal(
        open: analysis != null,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: analysis == null ? null : () => _review(analysis),
            child: Text(l.tagReviewTitle),
          ),
        ),
      ),
    );
  }
}
