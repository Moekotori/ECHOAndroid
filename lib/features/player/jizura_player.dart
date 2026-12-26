import 'package:material_ui/material_ui.dart';

import '../lyrics/jizura/jizura_options.dart';
import '../lyrics/jizura/jizura_page.dart';
import '../lyrics/jizura/jizura_settings_page.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';
import 'player_more_sheet.dart';
import 'player_options.dart';
import 'seek_scrub.dart';

/// 选中「Afterglow」样式时的播放页内容：把本机播放、队列、投送和播放设置交给 [JizuraLyricsPage]。
/// 顶栏「更多」打开与其他整页样式相同的操作抽屉。
class JizuraPlayer extends StatelessWidget {
  const JizuraPlayer({
    super.key,
    required this.lines,
    required this.clock,
    required this.lyricsLoading,
    required this.options,
    required this.onClose,
    required this.onCast,
    required this.onSettings,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool lyricsLoading;
  final PlayerOptions options;
  final VoidCallback onClose, onCast, onSettings;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = player.track;
    if (track == null) return const SizedBox.shrink();
    return JizuraLyricsPage(
      seekTarget: seekIdentity(player),
      trackKey: track.id,
      title: track.title,
      artist: track.artist,
      cover: track.cover,
      lines: lines,
      lyricsLoading: lyricsLoading,
      clock: clock,
      playing: player.playing,
      speed: player.speed,
      duration: player.duration,
      translation: settings.flag('translation'),
      options: JizuraOptions.of(settings),
      perSong: settings.flag(JizuraOptions.perSong),
      sharedRoll: settings.number(JizuraOptions.roll).round(),
      onSharedReroll: () => settings.set(
        JizuraOptions.roll,
        settings.number(JizuraOptions.roll) + 1,
      ),
      onSettings: () => openJizuraSettings(context),
      canPrevious: player.hasPrevious,
      canNext: player.hasNext,
      onToggle: player.toggle,
      onPrevious: player.previous,
      onNext: player.next,
      onSeek: (at) {
        player.seek(at);
        clock.sync();
      },
      onClose: onClose,
      onMore: () => showPlayerMoreSheet(
        context,
        player: player,
        options: options,
        onCast: onCast,
        onSettings: onSettings,
      ),
    );
  }
}
