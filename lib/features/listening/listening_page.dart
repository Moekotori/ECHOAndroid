import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
import '../../design/commit_slider.dart';
import '../../design/swap.dart';

import '../../l10n/localization.dart';
import 'listening_host_page.dart';

class ListeningPage extends StatefulWidget {
  const ListeningPage({super.key, required this.service});
  final ListeningRooms service;

  @override
  State<ListeningPage> createState() => _ListeningPageState();
}

class _ListeningPageState extends State<ListeningPage> {
  final _input = TextEditingController();
  final _name = TextEditingController(text: 'ECHO Mobile');
  final _password = TextEditingController();
  final _roomPassword = TextEditingController();
  ListeningState? _state;
  late final StreamSubscription<ListeningState> _subscription;
  String? _failure, _lockedRoom;
  bool _busy = false;
  int _operation = 0;
  double? _volume;

  @override
  void initState() {
    super.initState();
    _subscription = widget.service.states.listen((state) {
      setState(() {
        if (state.room?.id != _state?.room?.id ||
            state.serverName != _state?.serverName) {
          _volume = null;
        }
        if (state.room != null || state.connection == 'Offline') {
          _lockedRoom = null;
          _roomPassword.clear();
        }
        if (state.connection == 'Online') _password.clear();
        _state = state;
      });
    }, onError: (Object _) => setState(() => _failure = 'Generic'));
  }

  @override
  void dispose() {
    _subscription.cancel();
    for (final field in [_input, _name, _password, _roomPassword]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    final operation = ++_operation;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await action();
    } on PlatformException catch (error) {
      if (mounted && _operation == operation) {
        setState(() => _failure = error.code);
      }
    } catch (_) {
      if (mounted && _operation == operation) {
        setState(() => _failure = 'Generic');
      }
    } finally {
      if (mounted && _operation == operation) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    int? limit,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: limit,
      enabled: !_busy,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = _state;
    final service = widget.service;
    final error = _failure ?? state?.error;
    final room = state?.room;
    final passwordId = _lockedRoom ?? state?.passwordRoomId;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.listenTitle),
        actions: [
          if (AppUpdates.isAndroid)
            TextButton(
              onPressed: room != null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ListeningHostPage(),
                      ),
                    ),
              child: Text(l.listenHostOpen),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Swap(
              resize: true,
              alignment: AlignmentDirectional.topStart,
              child: error == null
                  ? const SizedBox(key: ValueKey('ok'), width: double.infinity)
                  : Padding(
                      key: ValueKey(error),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        _errorLabel(l, error),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
            ),
            BusyBar(
              busy:
                  state == null && error == null ||
                  _busy ||
                  state?.connection == 'Connecting' ||
                  state?.connection == 'Reconnecting',
            ),
            // 离线表单、连接中、大厅与房间之间整块淡入淡出，高度一并过渡；
            // 同一阶段内的刷新只更新内容。
            Swap(
              resize: true,
              alignment: AlignmentDirectional.topStart,
              child: Column(
                key: ValueKey(switch (state?.connection) {
                  null => 'none',
                  'Offline' => 'offline',
                  'Online' => room == null ? 'lobby' : 'room',
                  _ => 'linking',
                }),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (state?.connection == 'Offline') ...[
                    Text(l.listenHelp),
                    const SizedBox(height: 20),
                    _field(_input, l.listenServer, limit: 2048),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: _busy
                            ? null
                            : () => _input.text = 'wss://111.230.144.123',
                        child: Text(l.listenServerOption),
                      ),
                    ),
                    _field(_name, l.listenName, limit: 48),
                    _field(_password, l.listenServerPassword, secret: true),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => service.connect(
                                _input.text.trim(),
                                _name.text.trim(),
                                _password.text,
                              ),
                            ),
                      child: Text(l.listenConnect),
                    ),
                  ] else if (state != null) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(switch (state.connection) {
                        'Connecting' => l.listenConnecting,
                        'Reconnecting' => l.listenReconnecting,
                        _ =>
                          state.serverName.isEmpty
                              ? l.listenTitle
                              : state.serverName,
                      }),
                      trailing: TextButton(
                        onPressed: () => _run(service.disconnect),
                        child: Text(l.listenDisconnect),
                      ),
                    ),
                    if (state.connection == 'Online' && room == null) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l.listenRooms),
                        trailing: IconButton(
                          tooltip: l.listenRefresh,
                          icon: const Icon(Icons.refresh),
                          onPressed: _busy ? null : () => _run(service.refresh),
                        ),
                      ),
                      if (passwordId != null) ...[
                        _field(_roomPassword, l.listenPassword, secret: true),
                        Row(
                          children: [
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(() async {
                                      await service.dismissPassword();
                                      if (mounted) {
                                        setState(() {
                                          _lockedRoom = null;
                                          _roomPassword.clear();
                                        });
                                      }
                                    }),
                              child: Text(l.cancel),
                            ),
                            FilledButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(
                                      () => service.join(
                                        passwordId,
                                        _roomPassword.text,
                                      ),
                                    ),
                              child: Text(l.listenJoinRoom),
                            ),
                          ],
                        ),
                      ] else ...[
                        if (state.rooms.isEmpty && !_busy)
                          Text(l.listenEmptyRooms),
                        for (final item in state.rooms)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              item.locked
                                  ? Icons.lock_outline
                                  : Icons.headphones,
                            ),
                            title: Text(item.name),
                            subtitle: Text('${item.count} / ${item.capacity}'),
                            onTap: _busy
                                ? null
                                : () {
                                    if (item.locked) {
                                      setState(() => _lockedRoom = item.id);
                                    } else {
                                      _run(() => service.join(item.id, ''));
                                    }
                                  },
                          ),
                      ],
                    ],
                    if (state.connection == 'Online' && room != null) ...[
                      const Divider(),
                      Text(
                        room.name,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.music_note),
                        title: Text(
                          room.title.isEmpty ? l.listenWait : room.title,
                        ),
                        subtitle: Text(
                          [
                            if (room.artist.isNotEmpty) room.artist,
                            _audioLabel(l, state, room),
                          ].join(' · '),
                        ),
                      ),
                      if (state.yielded ||
                          state.audio == 'Error' ||
                          state.audio == 'Interrupted')
                        OutlinedButton(
                          onPressed: _busy ? null : () => _run(service.resume),
                          child: Text(l.listenResume),
                        ),
                      Text(l.listenVolume),
                      CommitSlider(
                        target: (service, state.serverName, room.id),
                        value: _volume ?? state.volume,
                        onPreview: (v) => setState(() => _volume = v),
                        onCancel: () => setState(() => _volume = null),
                        onCommit: _busy
                            ? null
                            : (v) async {
                                await _run(() => service.setVolume(v));
                                if (mounted) setState(() => _volume = null);
                              },
                      ),
                      if (room.members.isNotEmpty)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l.listenMembers),
                          subtitle: Text(room.members.join(' · ')),
                        ),
                      OutlinedButton(
                        onPressed: _busy ? null : () => _run(service.leave),
                        child: Text(l.listenLeave),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _audioLabel(
  AppLocalizations l,
  ListeningState state,
  ListeningRoom room,
) {
  if (state.yielded) return l.listenMuted;
  if (room.programme == 'Stopped') return l.listenWait;
  return switch (state.audio) {
    'Receiving' => l.listenReceiving,
    'Buffering' => l.listenBuffering,
    'Interrupted' => l.listenInterrupted,
    'Error' => l.listenPlaybackFailed,
    _ => l.listenPaused,
  };
}

String _errorLabel(AppLocalizations l, String error) => switch (error) {
  'SteamSpace' => l.listenSteamSpace,
  'ProtocolMismatch' || 'ServerTooOld' => l.listenServerOld,
  'ServerPasswordRequired' => l.listenServerAuth,
  'ServerFull' => l.listenServerFull,
  'RoomFull' => l.listenRoomFull,
  'WrongPassword' => l.listenWrongPassword,
  'InvalidInput' => l.listenInvalid,
  'RoomNotFound' => l.listenNotFound,
  'AlreadyInRoom' => l.listenAlreadyInRoom,
  'ServerUnreachable' => l.listenUnreachable,
  'OutputBusy' => l.listenOutputBusy,
  'PlaybackFailed' => l.listenPlaybackFailed,
  'RequestTimeout' || 'HeartbeatTimeout' => l.listenTimeout,
  'SlowReceiver' => l.listenSlow,
  'ConnectionClosed' || 'NotConnected' => l.listenClosed,
  _ => l.listenGeneric,
};
