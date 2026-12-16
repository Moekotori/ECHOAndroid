import 'dart:typed_data';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/page_surface.dart';
import 'package:echo_mobile/features/broadcast/radio_page.dart';
import 'package:echo_mobile/features/broadcast/recommended_stations.dart';
import 'package:echo_mobile/features/broadcast/station_artwork.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

/// 电台页独立预览：用与正式版相同的 [RadioPage]，电台目录和收听状态是本地样例。
///
/// `?theme=dark` 看深色；`?saved=none` 看没有「我的电台」；`?playing=<电台 id>` 指定正在收听的电台。
///
/// flutter build web -t tool/radio_preview.dart -o <目录>
void main() => runApp(const _App());

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    final light = Uri.base.queryParameters['theme'] != 'dark';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: ThemeData(
        brightness: light ? Brightness.light : Brightness.dark,
        extensions: [light ? EchoColors.light : EchoColors.dark],
      ),
      home: const _Preview(),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _player = PlayerController();
  late final _library = _SampleBroadcasts(_listen);

  void _listen(BroadcastStation station) => _player.play(stationTrack(station));

  @override
  void initState() {
    super.initState();
    final id = Uri.base.queryParameters['playing'] ?? 'guangzhou-music';
    final all = [...guangzhouStations, ...recommendedStations];
    if (all.where((s) => s.id == id).firstOrNull case final station?) {
      _listen(station);
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PlayerScope(
    player: _player,
    child: PageSurface(
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(bottom: false, child: RadioPage(library: _library)),
      ),
    ),
  );
}

class _SampleBroadcasts implements BroadcastLibrary {
  _SampleBroadcasts(this.onPlay)
    : _stations = Uri.base.queryParameters['saved'] == 'none'
          ? []
          : [
              BroadcastStation(
                id: 'saved-echo',
                name: 'ECHO Radio',
                url: recommendedStations.first.url,
                favorite: true,
              ),
              const BroadcastStation(
                id: 'saved-night',
                name: '深夜电台 FM88.5',
                url: 'https://example.com/night.mp3',
                genre: '夜谈',
              ),
            ];

  final void Function(BroadcastStation) onPlay;
  final List<BroadcastStation> _stations;

  @override
  Future<List<BroadcastStation>> stations() async => [..._stations];

  @override
  Future<List<BroadcastStation>> searchRadio(String query) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return [
      for (final (i, name) in [
        '$query FM',
        '$query Jazz',
        '$query Lounge',
      ].indexed)
        BroadcastStation(
          id: 'search-$i',
          name: name,
          url: 'https://example.com/$i.mp3',
          genre: 'Radio Browser',
        ),
    ];
  }

  @override
  Future<List<BroadcastStation>> addStation(String name, String url) async {
    _stations.add(BroadcastStation(id: url, name: name, url: url));
    return [..._stations];
  }

  @override
  Future<List<BroadcastStation>> favoriteStation(
    BroadcastStation station,
  ) async {
    final i = _stations.indexWhere((s) => s.url == station.url);
    if (i < 0) {
      _stations.add(
        BroadcastStation(
          id: station.id,
          name: station.name,
          url: station.url,
          genre: station.genre,
          favorite: true,
        ),
      );
    } else {
      final s = _stations[i];
      _stations[i] = BroadcastStation(
        id: s.id,
        name: s.name,
        url: s.url,
        genre: s.genre,
        favorite: !s.favorite,
      );
    }
    return [..._stations];
  }

  @override
  Future<List<BroadcastStation>> deleteStation(String id) async {
    _stations.removeWhere((s) => s.id == id);
    return [..._stations];
  }

  @override
  Future<void> playRadio(
    BroadcastStation station, {
    Uint8List? artwork,
  }) async => onPlay(station);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
