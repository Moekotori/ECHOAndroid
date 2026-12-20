import 'package:flutter/widgets.dart';

import '../library/track.dart';
import '../player/player_controller.dart';
import 'connected_device.dart';
import 'remote_controller.dart';

/// 这次点播是否交给电脑输出；为真时不要用手机播放器的暂停/继续代替点播。
bool playsOnPc(BuildContext context, SourceKind kind) {
  final device = ConnectedDevice.of(context);
  return kind == SourceKind.pc &&
      device.remoteMode &&
      device.controller != null;
}

/// 曲库点播的去向：PC 曲库在遥控模式下交给电脑输出，其余都在手机上播放。
///
/// 手机曲库永远在本机播放；投送到电脑走「播放到」。
void playFromLibrary(
  BuildContext context,
  SourceKind kind,
  Track track,
  List<Track> queue, {
  int? startIndex,
  bool albumQueue = false,
  String? albumId,
  int? albumCursor,
  bool shuffled = false,
}) {
  if (playsOnPc(context, kind)) {
    playOnPcNow(context, track, queue: queue, startIndex: startIndex);
    return;
  }
  PlayerScope.read(context).play(
    track,
    queue: queue,
    startIndex: startIndex,
    continuation: !albumQueue
        ? null
        : {
            'parentKind': 'album',
            if (kind == SourceKind.device &&
                (albumCursor != null || queue.length == 1000) &&
                (albumId ?? track.albumId) != null) ...{
              'search': 'albumTracks',
              'parentId': albumId ?? track.albumId,
              'cursor': albumCursor ?? queue.length,
              if (shuffled) 'shufflePages': true,
            },
          },
  );
}

/// 不看遥控模式，直接让已连接的电脑播放 [track]（曲目菜单「在电脑上播放」）。
void playOnPcNow(
  BuildContext context,
  Track track, {
  List<Track>? queue,
  int? startIndex,
}) {
  final device = ConnectedDevice.of(context);
  final remote = device.controller;
  if (remote == null) return;
  final list = queue != null && queue.contains(track) ? queue : [track];
  remote.playOnPc([
    for (final t in list)
      PcQueueEntry(
        id: t.id,
        title: t.title,
        artist: t.artist,
        durationMs: t.duration.inMilliseconds,
      ),
  ], startIndex ?? list.indexOf(track));
}
