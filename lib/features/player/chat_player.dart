import 'package:material_ui/material_ui.dart';

import '../../design/cover_tint.dart';
import '../lyrics/chat/chat_page.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../settings/settings_controller.dart';
import 'player_controller.dart';
import 'player_more_sheet.dart';
import 'player_options.dart';
import 'seek_scrub.dart';

/// 选中「消息」样式时的播放页内容：把本机播放、收藏、队列、投送、信号路径和
/// 播放设置交给 [ChatLyricsPage]。顶栏「更多」打开一张操作抽屉。
class ChatPlayer extends StatefulWidget {
  const ChatPlayer({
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
  State<ChatPlayer> createState() => _ChatPlayerState();
}

class _ChatPlayerState extends State<ChatPlayer> with TrackFavorite {
  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = player.track;
    if (track == null) return const SizedBox.shrink();
    final clock = widget.clock;
    return ChatLyricsPage(
      seekTarget: seekIdentity(player),
      title: track.title,
      artist: track.artist,
      album: track.album,
      cover: track.cover,
      hue: CoverTint.of(context),
      lines: widget.lines,
      lyricsLoading: widget.lyricsLoading,
      clock: clock,
      playing: player.playing,
      duration: player.duration,
      translation: settings.flag('translation'),
      pronunciation: settings.flag('lyricsPronunciation'),
      canPrevious: player.hasPrevious,
      canNext: player.hasNext,
      favorite: favorite,
      onFavorite: canFavorite ? setFavorite : null,
      onToggle: player.toggle,
      onPrevious: player.previous,
      onNext: player.next,
      onSeek: (at) {
        player.seek(at);
        clock.sync();
      },
      onClose: widget.onClose,
      onMore: () => showPlayerMoreSheet(
        context,
        player: player,
        options: widget.options,
        onCast: widget.onCast,
        onSettings: widget.onSettings,
      ),
    );
  }
}
