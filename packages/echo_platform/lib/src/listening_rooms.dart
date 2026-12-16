import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ListeningRoom {
  const ListeningRoom({
    required this.id,
    required this.name,
    this.locked = false,
    this.count = 0,
    this.capacity = 0,
    this.title = '',
    this.artist = '',
    this.programme = 'Stopped',
    this.members = const [],
  });

  factory ListeningRoom.fromMap(Map data) => ListeningRoom(
    id: data['id'] as String,
    name: data['name'] as String,
    locked: data['locked'] == true,
    count: data['count'] as int? ?? 0,
    capacity: data['capacity'] as int? ?? 0,
    title: data['title'] as String? ?? '',
    artist: data['artist'] as String? ?? '',
    programme: data['programme'] as String? ?? 'Stopped',
    members: List<String>.from(data['members'] as List? ?? const []),
  );
  final String id, name, title, artist, programme;
  final bool locked;
  final int count, capacity;
  final List<String> members;
}

class ListeningState {
  const ListeningState({
    this.connection = 'Offline',
    this.serverName = '',
    this.audio = 'Off',
    this.error,
    this.passwordRoomId,
    this.rooms = const [],
    this.room,
    this.yielded = false,
    this.volume = 1,
  });
  factory ListeningState.fromMap(Map data) => ListeningState(
    connection: data['connection'] as String,
    serverName: data['serverName'] as String? ?? '',
    audio: data['audio'] as String,
    error: data['error'] as String?,
    passwordRoomId: data['passwordRoomId'] as String?,
    yielded: data['yielded'] == true,
    volume: (data['volume'] as num).toDouble(),
    rooms: [
      for (final entry in data['rooms'] as List)
        ListeningRoom.fromMap(entry as Map),
    ],
    room: data['room'] is Map
        ? ListeningRoom.fromMap(data['room'] as Map)
        : null,
  );
  final String connection, serverName, audio;
  final String? error, passwordRoomId;
  final List<ListeningRoom> rooms;
  final ListeningRoom? room;
  final bool yielded;
  final double volume;
}

class ListeningRooms {
  const ListeningRooms();
  static ListeningRooms? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const ListeningRooms()
      : null;
  static const _methods = MethodChannel('app.echo.platform/listening');
  static const _events = EventChannel('app.echo.platform/listening/state');
  static final _states = _events.receiveBroadcastStream().map(
    (e) => ListeningState.fromMap(e as Map),
  );
  Stream<ListeningState> get states => _states;

  Future<void> connect(String input, String nickname, String password) =>
      _methods.invokeMethod('connect', {
        'input': input,
        'name': nickname,
        'password': password,
      });
  Future<void> join(String id, String password) =>
      _methods.invokeMethod('join', {'id': id, 'password': password});
  Future<void> refresh() => _methods.invokeMethod('refresh');
  Future<void> leave() => _methods.invokeMethod('leave');
  Future<void> disconnect() => _methods.invokeMethod('disconnect');
  Future<void> resume() => _methods.invokeMethod('resume');
  Future<void> dismissPassword() => _methods.invokeMethod('dismissPassword');
  Future<void> setVolume(double value) =>
      _methods.invokeMethod('volume', {'value': value});
}

class ListeningHost {
  const ListeningHost();

  static const _methods = MethodChannel('app.echo.platform/listening-host');
  static const _events = EventChannel('app.echo.platform/listening-host/state');

  Stream<Map<Object?, Object?>> get states =>
      _events.receiveBroadcastStream().cast<Map<Object?, Object?>>();

  Future<void> start(String name) =>
      _methods.invokeMethod<void>('start', {'roomName': name});

  Future<void> stop() => _methods.invokeMethod<void>('stop');
}
