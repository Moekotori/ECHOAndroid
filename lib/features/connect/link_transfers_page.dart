import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/device_library_page.dart';
import 'link_song_actions.dart';
import 'remote_controller.dart';

class LinkTransfersPage extends StatefulWidget {
  const LinkTransfersPage({
    super.key,
    required this.remote,
    required this.session,
    required this.library,
  });
  final RemoteController remote;
  final CompanionSession session;
  final LocalMusicLibrary? library;

  @override
  State<LinkTransfersPage> createState() => _LinkTransfersPageState();
}

class _LinkTransfersPageState extends State<LinkTransfersPage> {
  LinkTransferSession? _receiver;
  Timer? _pollTimer;
  List<LinkTransferItem> _items = [];
  int _generation = 0;
  bool _opening = false, _saving = false, _failed = false, _polling = false;
  bool get _current =>
      identical(widget.remote.companion, widget.session) &&
      widget.remote.connectedDevice?.canTransferSongs == true;

  @override
  void initState() {
    super.initState();
    widget.remote.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (!_current && (_receiver != null || _opening)) _closeReceiver();
  }

  Future<void> _start() async {
    if (!_current || _opening || _receiver != null) return;
    final generation = ++_generation;
    setState(() {
      _opening = true;
      _failed = false;
    });
    try {
      final receiver = await widget.session.transfers.open(
        'ECHO Mobile',
        receiveReady: true,
      );
      if (!mounted || generation != _generation || !_current) {
        await _end(receiver);
        return;
      }
      setState(() => _receiver = receiver);
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      await _poll();
    } on Exception {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _poll() async {
    final receiver = _receiver;
    if (_polling || _saving || receiver == null) return;
    _polling = true;
    try {
      final rows = await receiver.poll(receiveReady: true);
      if (mounted && !_saving && identical(receiver, _receiver)) {
        setState(() {
          _items = rows
              .where(
                (row) =>
                    row.direction == 'to-phone' &&
                    (row.state == 'queued' || row.state == 'transferring'),
              )
              .toList();
          _failed = false;
        });
      }
    } on LinkException catch (error) {
      if (mounted && identical(receiver, _receiver)) {
        if (const {401, 403, 404, 409, 410}.contains(error.status)) {
          _closeReceiver();
        }
        setState(() => _failed = true);
      }
    } on Exception {
      if (mounted && identical(receiver, _receiver)) {
        setState(() => _failed = true);
      }
    } finally {
      if (identical(receiver, _receiver)) _polling = false;
    }
  }

  Future<void> _receive(LinkTransferItem item, {bool cancel = false}) async {
    final receiver = _receiver;
    if (receiver == null || _saving || !_current || !_items.contains(item)) {
      return;
    }
    setState(() {
      _saving = true;
      _items = [];
    });
    try {
      if (cancel) {
        await receiver.cancel(item.id);
        return;
      }
      final result = await receiver.receiveToPhone(item);
      if (mounted && identical(receiver, _receiver)) {
        showEchoToast(
          context,
          result.acknowledged
              ? context.l10n.linkTrackSaved
              : context.l10n.linkSavedNoAck,
        );
        if (widget.library case final library?) {
          unawaited(refreshAfterLinkDownload(library));
        }
      }
    } on Exception {
      if (mounted && identical(receiver, _receiver)) {
        showEchoToast(context, context.l10n.linkFailure);
      }
    } finally {
      if (mounted && identical(receiver, _receiver)) {
        setState(() => _saving = false);
        unawaited(_poll());
      }
    }
  }

  void _closeReceiver() {
    _generation++;
    _pollTimer?.cancel();
    final receiver = _receiver;
    setState(() {
      _opening = false;
      _polling = false;
      _saving = false;
      _receiver = null;
      _items = [];
    });
    if (receiver != null) unawaited(_end(receiver));
  }

  Future<void> _end(LinkTransferSession receiver) async {
    try {
      await receiver.end();
    } on Exception {
      // The PC expires a receiver if the connection was already lost.
    }
  }

  @override
  void dispose() {
    widget.remote.removeListener(_sessionChanged);
    _generation++;
    _pollTimer?.cancel();
    if (_receiver case final receiver?) unawaited(_end(receiver));
    super.dispose();
  }

  Future<void> _openSender() async {
    if (widget.library case final library?) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => DeviceLibraryPage(
            library: library,
            onSelectTrack: (track) => sendLocalTrack(
              context,
              widget.remote,
              track.id,
              expectedSession: widget.session,
            ),
          ),
        ),
      );
      return;
    }
    try {
      final id = await pickIosLinkTrack(
        context,
        const IosAudioFiles(),
        context.l10n.linkSendTrack,
        () => _current,
      );
      if (!mounted || !_current || id == null) return;
      await sendLocalTrack(
        context,
        widget.remote,
        id,
        expectedSession: widget.session,
      );
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.linkFailure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.linkSendSongs)),
      body: ListenableBuilder(
        listenable: widget.remote,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          children: [
            ListTile(
              enabled: _current,
              leading: const Icon(Icons.upload),
              title: Text(l10n.linkSendTrack),
              onTap: _current ? _openSender : null,
            ),
            // 开始接收与等待接收之间淡入淡出；新到的歌原位展开。
            Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: _receiver == null
                  ? ListTile(
                      key: const ValueKey('receive'),
                      enabled: _current && !_opening,
                      leading: const Icon(Icons.download),
                      title: Text(l10n.linkReceiveSongs),
                      onTap: _current && !_opening ? _start : null,
                    )
                  : Column(
                      key: const ValueKey('waiting'),
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          title: Text(l10n.linkWaitingForSongs),
                          trailing: TextButton(
                            onPressed: _closeReceiver,
                            child: Text(l10n.linkCancelTransfer),
                          ),
                        ),
                        AnimatedRows(
                          children: [
                            for (final item in _items)
                              ListTile(
                                key: ValueKey(item.id),
                                leading: const Icon(Icons.audio_file_outlined),
                                title: Text(item.name),
                                subtitle: Text(
                                  '${(item.size / 1048576).toStringAsFixed(1)} MB',
                                ),
                                onTap: _saving || item.state != 'queued'
                                    ? null
                                    : () => _receive(item),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: l10n.linkCancelTransfer,
                                      icon: const Icon(Icons.close),
                                      onPressed: _saving
                                          ? null
                                          : () => _receive(item, cancel: true),
                                    ),
                                    if (item.state == 'queued')
                                      IconButton(
                                        tooltip: l10n.linkDownloadTrack,
                                        icon: const Icon(Icons.download),
                                        onPressed: _saving
                                            ? null
                                            : () => _receive(item),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
            BusyBar(busy: _opening || _saving),
            ExpandReveal(
              open: _failed || !_current,
              child: Text(l10n.linkFailure),
            ),
          ],
        ),
      ),
    );
  }
}
