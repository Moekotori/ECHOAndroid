import 'dart:async';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/listening/listening_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    theme: echoTheme(Brightness.light),
    localizationsDelegates: appLocalizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: ListeningPage(service: SampleListeningRooms()),
  ),
);

class SampleListeningRooms extends ListeningRooms {
  static const sample = ListeningRoom(
    id: 'room',
    name: 'Evening listening',
    title: 'Teardrop',
    artist: 'Massive Attack',
    programme: 'Playing',
    count: 2,
    capacity: 6,
    members: ['Desktop', 'ECHO Mobile'],
  );
  final _events = StreamController<ListeningState>.broadcast();
  var online = true, joined = true;
  double volume = 0.7;
  ListeningState get _state => ListeningState(
    connection: online ? 'Online' : 'Offline',
    serverName: 'LAN',
    rooms: online ? const [sample] : const [],
    room: joined ? sample : null,
    audio: joined ? 'Receiving' : 'Off',
    volume: volume,
  );

  @override
  Stream<ListeningState> get states async* {
    yield _state;
    yield* _events.stream;
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    _events.add(_state);
  }

  @override
  Future<void> leave() async {
    joined = false;
    _events.add(_state);
  }

  @override
  Future<void> disconnect() async {
    online = joined = false;
    _events.add(_state);
  }

  @override
  Future<void> join(String id, String password) async {
    joined = true;
    _events.add(_state);
  }

  @override
  Future<void> connect(String input, String nickname, String password) async {
    online = true;
    _events.add(_state);
  }

  @override
  Future<void> refresh() async {
    _events.add(_state);
  }
}
