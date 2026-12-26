import 'package:echo_platform/echo_platform.dart';

import '../player/player_controller.dart';
import 'recommended_stations.dart';
import 'station_artwork.dart';

/// 收听一个电台：先给播放器登记显示用的曲目（电台图、类型），再交给原生播放。
/// 存下的内置电台没有类型时补上，内置电台的打包图以字节随行，锁屏和通知用作封面，
/// 副标题显示类型而不是流地址的主机名。失败时抛出，由调用方提示。
Future<void> playStation(
  BroadcastLibrary library,
  PlayerController player,
  BroadcastStation station,
) async {
  player.expectBroadcast(stationTrack(station));
  await player.startLocal(
    () async => library.playRadio(
      BroadcastStation(
        id: station.id,
        name: station.name,
        url: station.url,
        genre: stationGenre(station),
        codec: station.codec,
        artwork: station.artwork,
        favorite: station.favorite,
      ),
      artwork: await bundledStationArtBytes(station),
    ),
  );
}

/// 一个电台相对当前播放的状态；[station] 用已保存的那份（有的话），曲目 ID 才对得上。
StationPlayback stationPlayback(
  PlayerController player,
  BroadcastStation station,
) {
  if (player.track?.id != station.mediaId) return StationPlayback.idle;
  if (player.hasError) return StationPlayback.failed;
  if (player.buffering) return StationPlayback.buffering;
  return player.playing ? StationPlayback.playing : StationPlayback.paused;
}
