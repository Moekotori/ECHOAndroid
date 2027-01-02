import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import 'remote_controller.dart';
import '../../design/echo_dialog.dart';

typedef _Json = Map<String, dynamic>;

/// Explicit import of portable listening history, bookmarks and lyric offsets.
class LinkPersonalSyncPage extends StatefulWidget {
  const LinkPersonalSyncPage({
    super.key,
    required this.remote,
    required this.session,
  });

  final RemoteController remote;
  final CompanionSession session;

  @override
  State<LinkPersonalSyncPage> createState() => _LinkPersonalSyncPageState();
}

class _LinkPersonalSyncPageState extends State<LinkPersonalSyncPage> {
  static const _local = EchoLocalSync();
  _Json? _pc, _phone;
  Object? _error;
  bool _busy = false;
  late final Object _target;

  LinkCollectionSync get _sync => widget.session.collectionSync;
  bool get _current =>
      mounted &&
      widget.remote.sessionKey == _target &&
      identical(widget.session, widget.remote.companion) &&
      widget.remote.connectedDevice != null;

  @override
  void initState() {
    super.initState();
    _target = widget.remote.sessionKey;
    _reload();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (_current) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read() async {
    final pc = await _sync.personal();
    if (!_current) return;
    final phone = await _local.call('personal');
    if (!_current) return;
    setState(() {
      _pc = pc;
      _phone = phone;
    });
  }

  Future<void> _reload() => _run(_read);

  Future<void> _apply({required bool fromPc}) => _run(() async {
    final pc = _pc!, phone = _phone!;
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(fromPc ? l10n.linkSyncFromPc : l10n.linkSyncFromPhone),
        content: Text(_counts(fromPc ? pc : phone)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.apply),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current) return;
    final latestPc = await _sync.personal();
    if (!_current) return;
    final latestPhone = await _local.call('personal');
    if (latestPc['revision'] != pc['revision'] ||
        latestPhone['revision'] != phone['revision']) {
      throw const LinkException(
        'Personal state changed after preview',
        status: 409,
      );
    }
    if (!_current) return;
    final result = await (fromPc
        ? _local.call('applyPersonal', {
            'expectedRevision': phone['revision'],
            'state': pc,
          })
        : _sync.importPersonal(pc['revision'] as String, phone));
    if (!mounted || !_current) return;
    localCollectionChanges.value++;
    showEchoToast(
      context,
      l10n.linkPersonalResult(
        result['historyAdded'] as int,
        result['bookmarksApplied'] as int,
        result['offsetsApplied'] as int,
        (result['missing'] as int) +
            (result['unsupportedBookmarks'] as int? ?? 0),
      ),
    );
    await _read();
  });

  Future<void> _resume() => _run(() async {
    final reviewed = _pc?['resume'] as _Json?;
    if (reviewed == null) return;
    final instance = widget.remote.connectedPlayback?.playbackId;
    final track = reviewed['track'] as _Json;
    final match = await _local.call('matchPersonal', {'track': track});
    if (!_current) return;
    final id = match['id'] as String?;
    if (id == null) throw const LinkException('No local match', status: 422);
    final latest = (await _sync.personal())['resume'] as _Json?;
    if (!_current) return;
    final latestTrack = latest?['track'] as _Json?;
    if (latestTrack == null ||
        (instance != null &&
            instance != widget.remote.connectedPlayback?.playbackId) ||
        track.entries.any((entry) => latestTrack[entry.key] != entry.value)) {
      throw const LinkException('PC track changed', code: 'stale_playback');
    }
    final duration = match['durationMs'] as int;
    final position = (latest!['positionMs'] as int).clamp(
      0,
      duration > 0 ? duration - 1 : 86400000,
    );
    await LocalPlayback.device!.play(
      id,
      trackIds: [id],
      from: Duration(milliseconds: position),
    );
  });

  String _counts(_Json state) => context.l10n.linkPersonalCounts(
    (state['history'] as List).length,
    (state['bookmarks'] as List).length,
    (state['lyricsOffsets'] as List).length,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(l10n.linkPersonalSync),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: l10n.reload,
              onPressed: _current && !_busy ? _reload : null,
            ),
          ],
        ),
        // 连接中断与内容之间淡入淡出。
        body: Swap(
          child: !_current
              ? Center(
                  key: const ValueKey('interrupted'),
                  child: Text(l10n.remoteConnectionInterrupted),
                )
              : ListView(
                  key: const ValueKey('list'),
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    BusyBar(busy: _busy),
                    ExpandReveal(
                      open: _error != null,
                      child: ListTile(
                        title: Text(switch (_error) {
                          LinkException(status: 404 || 501) =>
                            l10n.linkSyncUnsupported,
                          LinkException(status: 409) => l10n.linkSyncChanged,
                          LinkException(status: 422) =>
                            l10n.linkSyncLocalTrackMissing,
                          LinkException(code: 'stale_playback') =>
                            l10n.remoteTrackChanged,
                          _ => l10n.linkFailure,
                        }),
                      ),
                    ),
                    // 两端状态读到后整块淡入，续听项出现时高度一并过渡。
                    Swap(
                      resize: true,
                      alignment: Alignment.topCenter,
                      child: Column(
                        key: ValueKey((
                          _phone != null,
                          _pc != null,
                          _pc?['resume'] != null,
                        )),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_phone case final phone?)
                            ListTile(
                              title: Text(l10n.thisPhone),
                              subtitle: Text(_counts(phone)),
                            ),
                          if (_pc case final pc?)
                            ListTile(
                              title: Text(l10n.computer),
                              subtitle: Text(_counts(pc)),
                            ),
                          if (_pc != null && _phone != null)
                            OverflowBar(
                              children: [
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _apply(fromPc: false),
                                  child: Text(l10n.linkSyncFromPhone),
                                ),
                                FilledButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _apply(fromPc: true),
                                  child: Text(l10n.linkSyncFromPc),
                                ),
                              ],
                            ),
                          if (_pc?['resume'] case {
                            'track': {'title': final String title},
                          })
                            ListTile(
                              title: Text(l10n.resumeOnPhone),
                              subtitle: Text(title),
                              leading: const Icon(Icons.play_arrow_outlined),
                              onTap: _busy ? null : _resume,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
