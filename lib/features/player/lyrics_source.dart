import '../library/track.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';

/// 对齐 DeviceLyrics 的匹配条件。同一 ID 补全标签、改变来源或手选歌词时，
/// 各页面和系统组件都重读一次。播放位置、暂停和显示样式不影响歌词来源。
typedef LyricsSource = ({
  String id,
  String title,
  String artist,
  String album,
  Duration duration,
  bool ready,
  String priority,
  bool online,
  int revision,
});

LyricsSource lyricsSource(
  Track track,
  PlayerController player,
  SettingsController settings,
) => (
  id: track.id,
  title: track.title,
  artist: track.artist,
  album: track.album,
  duration: track.duration,
  ready: player.nativeState.sourceMetadataReady,
  priority: settings.text('lyricsPriority'),
  online: settings.flag('onlineLyrics'),
  revision: player.lyricsRevision,
);
