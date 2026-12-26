import 'package:material_ui/material_ui.dart';

import '../../design/echo_haptics.dart';
import '../library/device_playlist_actions.dart';
import '../library/share_device_audio.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/terminal/terminal_page.dart';
import '../settings/output_info.dart';
import '../settings/settings_controller.dart';
import 'output_verdict.dart';
import 'play_mode_sheet.dart';
import 'player_controller.dart';
import 'player_options.dart';
import 'queue_sheet.dart';
import 'seek_scrub.dart';
import 'signal_path_sheet.dart';

/// 选中 Terminal Code 样式时的播放页内容：把本机播放、队列、信号路径和各入口
/// 交给 [TerminalLyricsPage]。界面一律英文，曲目文字保持原样。
class TerminalPlayer extends StatelessWidget {
  const TerminalPlayer({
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
    final output = OutputInfo.of(context);
    final signal = _signal(output, settings, track.quality);
    final mode = _modeLabel(player.playMode);
    final ownFile =
        player.isNative &&
        player.nativeState.linkTrackId == null &&
        !player.isRadio &&
        !player.isPodcast;
    final canMode = !player.isRadio && !player.isPodcast;
    void cycleMode() {
      if (!canMode) return;
      EchoHaptics.selectionClick(context);
      cyclePlayMode(context, player);
    }

    void openSignal() => showSignalPath(context, options);
    void openQueue() => showQueue(context, player);
    final sleep = options.sleep;
    return TerminalLyricsPage(
      seekTarget: seekIdentity(player),
      track: TerminalTrack(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        format: _format(track.quality),
      ),
      lines: lines,
      lyricsLoading: lyricsLoading,
      clock: clock,
      playing: player.playing,
      duration: player.duration,
      upNext:
          player.isNative &&
              (player.playMode == PlayMode.sequential ||
                  player.playMode == PlayMode.smartRadio ||
                  player.playMode == PlayMode.loopAll)
          ? [
              for (final row in player.nativeState.upcoming)
                TerminalTrack(id: row.id, title: row.title, artist: row.artist),
            ]
          : [
              for (final t in _upNext(player, track))
                TerminalTrack(id: t.id, title: t.title, artist: t.artist),
            ],
      mode: player.isRadio
          ? 'live radio'
          : player.isPodcast
          ? 'podcast'
          : mode,
      signal: signal,
      sleep: sleep > 0 ? sleep : 0,
      translation: settings.flag('translation'),
      pronunciation: settings.flag('lyricsPronunciation'),
      offsetMs: -clock.delay.inMilliseconds,
      onToggle: player.toggle,
      onPrevious: player.previous,
      onNext: player.next,
      onSeek: (at) {
        player.seek(at);
        clock.sync();
      },
      onClose: onClose,
      onCycleMode: cycleMode,
      onChooseMode: canMode ? () => showPlayModeSheet(context, player) : null,
      onOpenQueue: openQueue,
      onOpenSignal: openSignal,
      onMore: onSettings,
      commands: [
        TerminalCommand('/queue', 'Show the play queue', openQueue),
        TerminalCommand(
          '/cast',
          'Play on another device',
          onCast,
          value: options.target.isLocal ? 'this phone' : options.target.name,
        ),
        TerminalCommand(
          '/signal',
          'Inspect the signal path',
          openSignal,
          value: signal.verdict,
        ),
        if (canMode)
          TerminalCommand('/mode', 'Change play mode', cycleMode, value: mode),
        if (ownFile && !track.id.startsWith('incoming:'))
          TerminalCommand(
            '/like',
            'Toggle favorite',
            () => toggleDeviceFavorite(context, track.id),
          ),
        if (ownFile && !track.id.startsWith('cloud:'))
          TerminalCommand(
            '/share',
            'Share this audio file',
            () => shareDeviceAudio(context, track.id),
          ),
        TerminalCommand(
          '/settings',
          'Sleep timer, EQ and lyrics style',
          onSettings,
          value: switch (sleep) {
            0 => null,
            -1 => 'sleep · end of track',
            _ => 'sleep ${sleep}m',
          },
        ),
      ],
    );
  }

  TerminalSignal _signal(
    OutputInfo o,
    SettingsController s,
    AudioQuality quality,
  ) {
    final format = _format(quality) ?? 'audio';
    if (!options.target.isLocal) {
      return TerminalSignal(
        verdict: 'streaming',
        path: '$format → ${options.target.name}',
      );
    }
    final (:verdict, :pure) = outputVerdict(o, s);
    final rate = o.format.contains('Hz') ? ' · ${o.format}' : '';
    return TerminalSignal(
      verdict: verdict,
      path: '$format → ${o.usb ? o.device : 'phone speaker'}$rate',
      pure: pure,
    );
  }
}

String? _format(AudioQuality q) => switch (q.tier) {
  QualityTier.hiRes => '${q.codec} ${q.spec}',
  QualityTier.dsd => q.spec,
  QualityTier.lossy => q.badge,
  QualityTier.lossless => q.codec.isEmpty ? null : q.codec,
};

String _modeLabel(PlayMode m) => switch (m) {
  PlayMode.sequential => 'in order',
  PlayMode.loopAll => 'loop all',
  PlayMode.loopOne => 'loop one',
  PlayMode.shuffle => 'shuffle',
  PlayMode.smartRadio => 'local smart radio',
};

/// 接下来几首。单曲循环是本曲；随机只知道下一首；列表循环在末尾接回开头。
List<Track> _upNext(PlayerController p, Track track) {
  if (p.isRadio || p.isPodcast) return const [];
  switch (p.playMode) {
    case PlayMode.loopOne:
      return [track];
    case PlayMode.shuffle:
      return [?p.shuffledNext];
    case PlayMode.sequential || PlayMode.loopAll || PlayMode.smartRadio:
      final q = p.sampleQueue;
      final i = p.sampleQueueIndex;
      if (i < 0) return const [];
      return [
        ...q.skip(i + 1),
        if (p.playMode == PlayMode.loopAll) ...q.take(i),
      ].take(8).toList();
  }
}
