import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/page_loader.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_widgets.dart';
import '../connect/connected_device.dart';
import '../library/track.dart';
import '../player/player_controller.dart';
import 'cloud_connection_sheet.dart';
import 'cloud_track.dart';

class CloudDirectoryPage extends StatefulWidget {
  const CloudDirectoryPage({
    super.key,
    required this.library,
    required this.source,
    this.path = const [],
    this.index,
  });

  final CloudLibrary library;
  final CloudSource source;
  final List<CloudEntry> path;
  final CloudIndexLibrary? index;

  @override
  State<CloudDirectoryPage> createState() => _CloudDirectoryPageState();
}

class _CloudDirectoryPageState extends State<CloudDirectoryPage> {
  final _entries = <String, CloudEntry>{};

  /// 读到的新一页（含首屏）错开淡入，往回滚动时旧行不重播。
  final _reveal = AppendReveal();
  List<CloudEntry> _visible = const [];
  String? _cursor;
  // Provider cursors can be opaque. Keep the exact page boundary for each
  // playable row count, even when a directory also contains subfolders.
  final _pageEnds = <int, String?>{};
  int _songs = 0;
  bool _loading = true;
  final _downloads = <String>{};
  Object? _error;
  bool _retryFirst = true;
  int _generation = 0;
  String _query = '';
  CloudIndexStatus? _indexStatus;
  bool _requestingStatus = false;
  Timer? _statusTimer;
  Timer? _queryTimer;

  Future<void> _download(CloudEntry item) async {
    if (_downloads.contains(item.key)) return;
    setState(() => _downloads.add(item.key));
    try {
      await const OfflineAudio().download(
        widget.source.id,
        item.key,
        item.name,
      );
      if (mounted) showEchoToast(context, context.l10n.offlineDownloaded);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.offlineFileError);
    } finally {
      if (mounted) setState(() => _downloads.remove(item.key));
    }
  }

  @override
  void initState() {
    super.initState();
    _load(first: true);
    if (widget.index != null) _checkIndex();
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _queryTimer?.cancel();
    super.dispose();
  }

  void _applyQuery(String value, {bool immediate = false}) {
    final term = value.trim();
    if (_query == term && !(immediate && _queryTimer?.isActive == true)) return;
    _queryTimer?.cancel();
    _query = term;
    _generation++;
    setState(() {
      _entries.clear();
      _visible = const [];
      _cursor = null;
      _loading = true;
      _error = null;
    });
    if (immediate || term.isEmpty) {
      _load(first: true);
    } else {
      _queryTimer = Timer(
        const Duration(milliseconds: 220),
        () => _load(first: true),
      );
    }
  }

  Future<void> _checkIndex([String? command]) async {
    if (_requestingStatus) return;
    _statusTimer?.cancel();
    _requestingStatus = true;
    try {
      final previous = _indexStatus;
      final current = await widget.index!.status(
        widget.source.id,
        command: command,
      );
      if (!mounted) return;
      setState(() => _indexStatus = current);
      if (current.running) {
        _statusTimer = Timer(const Duration(seconds: 1), _checkIndex);
      } else if ((command == 'start' || previous?.running == true) &&
          current.indexed &&
          current.error == null) {
        await _load(first: true);
      }
    } catch (error) {
      if (mounted) showEchoToast(context, cloudError(context, error));
    } finally {
      _requestingStatus = false;
    }
  }

  Future<void> _load({required bool first}) async {
    if (!first && (_loading || _cursor == null)) return;
    _queryTimer?.cancel();
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _retryFirst = first;
    });
    final cursor = first ? null : _cursor;
    try {
      final page = widget.index == null
          ? await widget.library.browse(
              widget.source,
              folder: widget.path.lastOrNull?.key,
              cursor: cursor,
            )
          : await widget.index!.search(widget.source.id, _query, cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        _reveal.mark(first ? 0 : _visible.length);
        if (first) {
          _entries.clear();
          _pageEnds.clear();
          _songs = 0;
        }
        for (final entry in page.entries) {
          if (!_entries.containsKey(entry.key) && !entry.isFolder) _songs++;
          _entries[entry.key] = entry;
        }
        _visible = _entries.values.toList(growable: false);
        _cursor = page.nextCursor != cursor ? page.nextCursor : null;
        _pageEnds[_songs] = _cursor;
      });
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Widget _indexControls(AppLocalizations l10n) {
    final status = _indexStatus;
    final running = status?.running == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: l10n.search,
            ),
            enabled: status?.indexed == true,
            textInputAction: TextInputAction.search,
            maxLength: 256,
            buildCounter:
                (_, {required currentLength, required isFocused, maxLength}) =>
                    null,
            onChanged: _applyQuery,
            onSubmitted: (value) => _applyQuery(value, immediate: true),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              running
                  ? l10n.cloudIndexScanning(status!.scanned)
                  : l10n.cloudIndexCount(status?.count ?? 0),
            ),
            subtitle: status?.error == null
                ? null
                : Text(
                    cloudError(
                      context,
                      PlatformException(code: status!.error!),
                    ),
                  ),
            trailing: TextButton(
              onPressed: () => _checkIndex(running ? 'cancel' : 'start'),
              child: Text(running ? l10n.cancel : l10n.cloudIndexSync),
            ),
          ),
          BusyBar(busy: running),
        ],
      ),
    );
  }

  void _open(CloudEntry folder) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => CloudDirectoryPage(
        library: widget.library,
        source: widget.source,
        path: [...widget.path, folder],
      ),
    ),
  );

  Track _track(CloudEntry entry) => cloudTrack(
    widget.source,
    entry,
    folder: widget.path.lastOrNull?.name ?? '',
  );

  void _play(CloudEntry entry) {
    context
        .getInheritedWidgetOfExactType<ConnectedDevice>()
        ?.controller
        ?.setRemoteMode(false);
    final player = PlayerScope.read(context);
    if (player.track?.id == entry.trackId && !player.ended) {
      player.toggle();
      return;
    }
    final songs = _visible.where((item) => !item.isFolder).toList();
    final index = songs.indexOf(entry);
    if (index < 0) return;
    final start = songs.length <= 200 ? 0 : (index - 50).clamp(0, index);
    final end = _pageEnds.keys.lastWhere((end) => end <= start + 200);
    final cursor = _pageEnds[end];
    player.playCloudEntries(
      widget.source.id,
      [for (final file in songs.getRange(start, end)) (_track(file), file)],
      index - start,
      entireQueue: true,
      continuation: cursor == null
          ? null
          : {
              'view': widget.index == null ? 'directory' : 'index',
              'folder': ?widget.path.lastOrNull?.key,
              'query': _query,
              'cursor': cursor,
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final source = widget.source;
    final label = source.name.isEmpty ? source.provider.label : source.name;
    final entries = _visible;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.index != null
              ? l10n.cloudIndexedLibrary
              : widget.path.lastOrNull?.name ?? label,
        ),
        backgroundColor: const Color(0x00000000),
        actions: [
          if (widget.index == null &&
              widget.path.isEmpty &&
              CloudIndexLibrary.device != null)
            IconButton(
              tooltip: l10n.cloudIndexedLibrary,
              icon: const Icon(Icons.library_music_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => CloudDirectoryPage(
                    library: widget.library,
                    source: source,
                    index: CloudIndexLibrary.device,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: l10n.cloudRefresh,
            onPressed: _loading ? null : () => _load(first: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (!_loading) await _load(first: true);
        },
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(
            left: 12,
            right: 12,
            bottom: MediaQuery.paddingOf(context).bottom + 12,
          ),
          itemCount: entries.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              if (widget.index != null) return _indexControls(l10n);
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Text(
                  [
                    source.provider.label,
                    ...widget.path.map((folder) => folder.name),
                  ].join(' / '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.fg2),
                ),
              );
            }
            if (index <= entries.length) {
              final item = entries[index - 1];
              final current =
                  !item.isFolder && player.track?.id == item.trackId;
              return _reveal.wrap(
                index - 1,
                ListTile(
                  key: ValueKey(item.key),
                  leading: Icon(
                    item.isFolder
                        ? Icons.folder_outlined
                        : Icons.audiotrack_rounded,
                  ),
                  title: Text(
                    item.isFolder || item.title.isEmpty
                        ? item.name
                        : item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: item.artist == null ? null : Text(item.artist!),
                  trailing: item.isFolder || !AppUpdates.isAndroid
                      ? SwapIcon(
                          item.isFolder
                              ? Icons.chevron_right_rounded
                              : current && (player.playing || player.buffering)
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        )
                      : IconButton(
                          tooltip: context.l10n.offlineDownloadAction,
                          onPressed: _downloads.contains(item.key)
                              ? null
                              : () => _download(item),
                          icon: Swap(
                            pop: true,
                            child: _downloads.contains(item.key)
                                ? const SizedBox(
                                    key: ValueKey('downloading'),
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.download_for_offline_outlined,
                                    key: ValueKey('download'),
                                  ),
                          ),
                        ),
                  onTap: item.isFolder ? () => _open(item) : () => _play(item),
                ),
              );
            }
            // 列表末尾：读取中、出错、加载更多、空目录之间淡入淡出。
            return Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: _loading
                  ? const Padding(
                      key: ValueKey('loading'),
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : _error != null
                  ? BroadcastFeedback(
                      key: const ValueKey('error'),
                      cloudError(context, _error),
                      onRetry: () => _load(first: _retryFirst),
                    )
                  : _cursor != null
                  ? PageLoader(
                      key: ValueKey((_generation, _cursor)),
                      load: () => _load(first: false),
                    )
                  : entries.isEmpty
                  ? BroadcastFeedback(
                      key: const ValueKey('empty'),
                      l10n.cloudEmptyDirectory,
                      icon: Icons.folder_open_rounded,
                    )
                  : const SizedBox(
                      key: ValueKey('end'),
                      width: double.infinity,
                    ),
            );
          },
        ),
      ),
    );
  }
}
