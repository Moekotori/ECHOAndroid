import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../settings/local_audio_capabilities.dart';
import 'moment_name_dialog.dart';
import 'player_controller.dart';
import 'player_sheet.dart';
import 'track_bookmarks.dart';
import '../../design/echo_dialog.dart';

void showTrackClips(
  BuildContext context,
  PlayerController player,
  Track track,
) {
  showPlayerSheet<void>(
    context,
    title: context.l10n.trackClipTitle,
    subtitle: track.title,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: _TrackClips(player: player, track: track),
    ),
  );
}

class _TrackClips extends StatefulWidget {
  const _TrackClips({required this.player, required this.track});

  final PlayerController player;
  final Track track;

  @override
  State<_TrackClips> createState() => _TrackClipsState();
}

class _TrackClipsState extends State<_TrackClips> {
  static const _library = LocalLibraryTools();
  static const _playback = LocalPlaybackQueue();

  late int _start = widget.player.nativeState.abLoop?.startMs ?? 0;
  // A missing B is distinct from dragging the right handle all the way to 0.
  late int _end = widget.player.nativeState.abLoop?.endMs ?? -1;
  static const _files = LocalLibraryFiles();
  late final _assigned = _files.cueAssignment(widget.track.id);
  late final _chapters = const LocalLibraryFiles().cueChapters(widget.track.id);
  late var _clips = _library.clips(widget.track.id);
  bool _busy = false;
  bool _invalidPoint = false;
  static const _minimumMs = 500;

  void _reload() {
    final clips = _library.clips(widget.track.id)..ignore();
    setState(() {
      _clips = clips;
    });
  }

  void _mark({required bool start, required int duration}) {
    final position = _position.clamp(0, duration);
    setState(() {
      _invalidPoint = start
          ? position + _minimumMs > duration
          : position - _start < _minimumMs;
      if (_invalidPoint) return;
      if (start) {
        _start = position;
        if (_end < _start + _minimumMs) _end = -1;
      } else {
        _end = position;
      }
    });
  }

  int get _position => widget.player.position.inMilliseconds;
  String _stamp(int ms) =>
      '${formatDuration(Duration(milliseconds: ms))}.${(ms % 1000 ~/ 100)}';

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loop({bool play = false}) => _playback.setAbLoop(
    widget.track.id,
    startMs: _start,
    endMs: _end,
    play: play,
  );

  Future<void> _chooseCue({required bool clear}) => _run(() async {
    final l = context.l10n;
    final selection = clear ? null : await _files.chooseCue(widget.track.id);
    if (!mounted || !clear && selection == null) return;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(clear ? l.cueAutomatic : l.cueAssign),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selection != null) ...[
              Text(selection.audio),
              const SizedBox(height: 8),
              for (final title in selection.tracks) Text(title),
              const SizedBox(height: 12),
            ],
            Text(l.cueAssignHint),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.rescan),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _files.assignCue(widget.track.id, selection?.token);
    if (mounted) {
      showEchoToast(context, l.scanStarted);
      Navigator.of(context).pop();
    }
  });

  Future<void> _save() async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    final start = _start, end = _end;
    final saved = await showMomentNameDialog(
      context,
      title: context.l10n.clipName,
      initial: '${_stamp(start)} – ${_stamp(end)}',
      save: (label) => _library.saveClip(widget.track.id, label, start, end),
    );
    if (saved && mounted) _reload();
  }

  Future<void> _delete(LibraryToolRow clip) async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    final l = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.clipDelete),
        content: Text(clip['label'] as String),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.clipDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _library.deleteClip(clip['id'] as String);
      if (mounted) _reload();
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final l = context.l10n;
      final state = widget.player.nativeState;
      final duration = state.duration.isNegative
          ? 0
          : state.duration.inMilliseconds;
      final left = _start.clamp(0, duration);
      final right = _end < 0 ? duration : _end.clamp(left, duration);
      final sameTrack = state.trackId == widget.track.id;
      final current = sameTrack && duration > 0;
      final enabled = !_busy && current;
      final valid =
          !_invalidPoint &&
          _start >= 0 &&
          _end - _start >= _minimumMs &&
          _end <= duration;
      final loop = current ? state.abLoop : null;
      final changed =
          loop != null &&
          valid &&
          (loop.startMs != _start || loop.endMs != _end);
      final hint = !sameTrack
          ? l.clipTrackChanged
          : !current
          ? l.loading
          : duration < _minimumMs || _invalidPoint
          ? l.clipMinLength
          : !valid
          ? l.clipPickRange
          : '${l.duration}  ${_stamp(_end - _start)}';

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BusyBar(busy: _busy),
          if (current && duration >= _minimumMs)
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                // Both times already follow the handles below. Floating labels
                // would overlap for short clips and cover the sheet title.
                showValueIndicator: ShowValueIndicator.never,
                minThumbSeparation: 0,
              ),
              child: RangeSlider(
                max: duration.toDouble(),
                values: RangeValues(left.toDouble(), right.toDouble()),
                semanticFormatterCallback: (value) => _stamp(value.round()),
                onChanged: !enabled
                    ? null
                    : (range) {
                        setState(() {
                          _start = range.start.round();
                          _end = range.end.round();
                          _invalidPoint = _end - _start < _minimumMs;
                        });
                      },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Semantics(
              liveRegion: _invalidPoint || !current,
              child: Text(hint, style: Theme.of(context).textTheme.bodySmall),
            ),
          ),
          ListTile(
            title: Text(l.clipSetStart),
            trailing: Text(_stamp(_start)),
            enabled: enabled && duration >= _minimumMs,
            onTap: () => _mark(start: true, duration: duration),
          ),
          ListTile(
            title: Text(l.clipSetEnd),
            trailing: Text(_end < 0 ? '—' : _stamp(_end)),
            enabled: enabled && duration >= _minimumMs,
            onTap: () => _mark(start: false, duration: duration),
          ),
          ListTile(
            title: Text(loop == null ? l.clipStartLoop : l.clipStopLoop),
            trailing: !changed
                ? null
                : TextButton(
                    onPressed: enabled ? () => _run(_loop) : null,
                    child: Text(l.clipUpdateLoop),
                  ),
            enabled: enabled && (loop != null || valid),
            onTap: () => _run(
              () =>
                  loop != null ? _playback.setAbLoop(widget.track.id) : _loop(),
            ),
          ),
          ListTile(
            title: Text(l.clipSave),
            enabled: enabled && valid,
            onTap: _save,
          ),
          if (!isIosAudioHost)
            FutureBuilder<bool?>(
              future: _assigned,
              builder: (context, snapshot) {
                final assigned = snapshot.data;
                if (assigned == null) return const SizedBox.shrink();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      title: Text(l.cueAssign),
                      subtitle: Text(l.cueAssignSingle),
                      enabled: !_busy,
                      onTap: () => _chooseCue(clear: false),
                    ),
                    if (assigned)
                      ListTile(
                        title: Text(l.cueAutomatic),
                        enabled: !_busy,
                        onTap: () => _chooseCue(clear: true),
                      ),
                  ],
                );
              },
            ),
          TrackBookmarks(
            player: widget.player,
            trackId: widget.track.id,
            enabled: enabled,
          ),
          if (!isIosAudioHost)
            FutureBuilder(
              future: _chapters,
              builder: (context, snapshot) {
                final chapters = snapshot.data;
                if (chapters == null || chapters.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SheetLabel(l.cueChapters),
                    for (final (index, ms) in chapters)
                      ListTile(
                        title: Text(
                          'INDEX ${index.toString().padLeft(2, '0')}',
                        ),
                        trailing: Text(_stamp(ms)),
                        enabled: enabled && ms >= 0 && ms < duration,
                        onTap: () =>
                            widget.player.seek(Duration(milliseconds: ms)),
                      ),
                  ],
                );
              },
            ),
          FutureBuilder(
            future: _clips,
            // 读取中、失败与片段列表之间淡入淡出，高度一并过渡。
            builder: (context, snapshot) {
              final clips = snapshot.data;
              return Swap(
                resize: true,
                alignment: Alignment.topCenter,
                child: clips == null
                    ? snapshot.hasError
                          ? EchoEmptyState(
                              key: const ValueKey('failed'),
                              dense: true,
                              title: l.libraryActionFailed,
                              action: l.retry,
                              onAction: _reload,
                            )
                          : const LinearProgressIndicator(
                              key: ValueKey('loading'),
                            )
                    : Column(
                        key: const ValueKey('clips'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (clips.isNotEmpty) SheetLabel(l.clipSaved),
                          for (final clip in clips)
                            ListTile(
                              title: Text(clip['label'] as String),
                              subtitle: Text(
                                '${_stamp(clip['startMs'] as int)} – ${_stamp(clip['endMs'] as int)}',
                              ),
                              leading: const Icon(Icons.play_arrow_rounded),
                              onTap: enabled
                                  ? () => _run(() async {
                                      setState(() {
                                        _invalidPoint = false;
                                        _start = clip['startMs'] as int;
                                        _end = clip['endMs'] as int;
                                      });
                                      await _loop(play: true);
                                    })
                                  : null,
                              trailing: IconButton(
                                tooltip: l.clipDelete,
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: _busy ? null : () => _delete(clip),
                              ),
                            ),
                        ],
                      ),
              );
            },
          ),
        ],
      );
    },
  );
}
