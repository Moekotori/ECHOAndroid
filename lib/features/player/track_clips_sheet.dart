import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import 'player_controller.dart';
import 'player_sheet.dart';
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
  late int _end = widget.player.nativeState.abLoop?.endMs ?? 0;
  late var _clips = _library.clips(widget.track.id);
  bool _busy = false;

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

  Future<void> _save() async {
    final l = context.l10n;
    var name = '';
    final label = await showEchoDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.clipName),
        content: TextField(
          autofocus: true,
          maxLength: 100,
          onChanged: (value) => name = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, name.trim()),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (label == null || label.isEmpty || !mounted) return;
    await _library.saveClip(widget.track.id, label, _start, _end);
    if (mounted) setState(() => _clips = _library.clips(widget.track.id));
  }

  Future<void> _delete(LibraryToolRow clip) async {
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
    await _library.deleteClip(clip['id'] as String);
    if (mounted) setState(() => _clips = _library.clips(widget.track.id));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final l = context.l10n;
      final state = widget.player.nativeState;
      final current =
          state.trackId == widget.track.id && state.duration > Duration.zero;
      final enabled = !_busy && current;
      final valid =
          _end - _start >= 500 && _end <= state.duration.inMilliseconds;
      final active = current && state.abLoop != null;

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          BusyBar(busy: _busy),
          ListTile(
            title: Text(l.clipSetStart),
            trailing: Text(_stamp(_start)),
            onTap: enabled ? () => setState(() => _start = _position) : null,
          ),
          ListTile(
            title: Text(l.clipSetEnd),
            trailing: Text(_stamp(_end)),
            onTap: enabled ? () => setState(() => _end = _position) : null,
          ),
          ListTile(
            title: Text(active ? l.clipStopLoop : l.clipStartLoop),
            onTap: enabled && (active || valid)
                ? () => _run(
                    () =>
                        active ? _playback.setAbLoop(widget.track.id) : _loop(),
                  )
                : null,
          ),
          ListTile(
            title: Text(l.clipSave),
            onTap: enabled && valid ? () => _run(_save) : null,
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
                          ? Text(
                              l.libraryActionFailed,
                              key: const ValueKey('failed'),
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
                                        _start = clip['startMs'] as int;
                                        _end = clip['endMs'] as int;
                                      });
                                      await _loop(play: true);
                                    })
                                  : null,
                              trailing: IconButton(
                                tooltip: l.clipDelete,
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: _busy
                                    ? null
                                    : () => _run(() => _delete(clip)),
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
