import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/echo_haptics.dart';
import '../library/track.dart';
import '../lyrics/catbot/catbot_page.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../settings/output_info.dart';
import '../settings/settings_controller.dart';
import 'catbot_live_signal.dart';
import 'output_verdict.dart';
import 'play_mode_sheet.dart';
import 'player_controller.dart';
import 'player_options.dart';
import 'queue_sheet.dart';
import 'seek_scrub.dart';

/// 选中 CatBot:3 样式时的播放页内容：把本机播放、队列、输出判定和原生频谱交给
/// [CatbotLyricsPage]。界面一律英文，曲目文字保持原样。
///
/// 频谱只在本机播放、页面可见且应用在前台时读取。
class CatbotPlayer extends StatefulWidget {
  const CatbotPlayer({
    super.key,
    required this.lines,
    required this.clock,
    required this.lyricsLoading,
    required this.options,
    required this.onClose,
    required this.onSettings,
  });

  final List<LyricLine> lines;
  final LyricsClock clock;
  final bool lyricsLoading;
  final PlayerOptions options;
  final VoidCallback onClose, onSettings;

  @override
  State<CatbotPlayer> createState() => _CatbotPlayerState();
}

class _CatbotPlayerState extends State<CatbotPlayer> {
  final _signal = LiveCatbotSignal();
  late final AppLifecycleListener _lifecycle;
  var _foreground = true;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final foreground = state == AppLifecycleState.resumed;
        if (foreground == _foreground) return;
        // 锁屏后可能不会再 build，立即释放原生频谱采集。
        if (!foreground) _signal.listening = false;
        setState(() => _foreground = foreground);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _signal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = player.track;
    if (track == null) {
      _signal.listening = false;
      return const SizedBox.shrink();
    }
    final local = widget.options.target.isLocal;
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final output = OutputInfo.of(context);
    _signal.listening =
        local &&
        player.isNative &&
        player.playing &&
        _foreground &&
        visible &&
        !output.direct;
    final canMode = !player.isRadio && !player.isPodcast;
    return CatbotLyricsPage(
      seekTarget: seekIdentity(player),
      track: CatbotTrack(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        quality: _quality(track),
        codec: track.quality.codec.isEmpty ? null : track.quality.codec,
        output: local
            ? outputVerdict(output, settings).verdict
            : widget.options.target.name,
      ),
      cover: CoverImage(track.cover, radius: 0, border: false),
      lines: widget.lines,
      clock: widget.clock,
      signal: _signal,
      lyricsLoading: widget.lyricsLoading,
      translation: settings.flag('translation'),
      playing: player.playing,
      duration: player.duration,
      mode: player.isPodcast ? 'podcast' : _modeLabel(player.playMode),
      onToggle: player.toggle,
      onPrevious: player.previous,
      onNext: player.next,
      onSeek: (at) {
        player.seek(at);
        widget.clock.sync();
      },
      onClose: widget.onClose,
      onChooseMode: canMode ? () => showPlayModeSheet(context, player) : null,
      onCycleMode: () {
        if (!canMode) return;
        EchoHaptics.selectionClick(context);
        cyclePlayMode(context, player);
      },
      onOpenQueue: () => showQueue(context, player),
      onMore: widget.onSettings,
    );
  }
}

/// 曲目本身的规格，例如 `24 bit / 96 kHz`、`44.1 kHz`、`320 kbps`、`DSD64`。
/// 不读输出端的格式，免得系统混音重采样后把 44.1 kHz 显示成 48 kHz。
String? _quality(Track track) {
  final q = track.quality;
  String khz(double k) => '${k == k.roundToDouble() ? k.round() : k} kHz';
  switch (q.tier) {
    case QualityTier.dsd:
      return q.spec;
    case QualityTier.lossy:
      return q.spec.endsWith('k')
          ? '${q.spec.substring(0, q.spec.length - 1)} kbps'
          : q.spec;
    case QualityTier.hiRes || QualityTier.lossless:
      final spec = q.spec.split('/');
      final bits = spec.length == 2 ? int.tryParse(spec.first) : null;
      final rate = track.sampleRateHz != null
          ? khz(track.sampleRateHz! / 1000)
          : spec.length == 2 && double.tryParse(spec.last) != null
          ? khz(double.parse(spec.last))
          : null;
      if (bits != null && rate != null) return '$bits bit / $rate';
      return rate;
  }
}

String _modeLabel(PlayMode m) => switch (m) {
  PlayMode.sequential => 'in order',
  PlayMode.loopAll => 'loop all',
  PlayMode.loopOne => 'loop one',
  PlayMode.shuffle => 'shuffle',
  PlayMode.smartRadio => 'local smart radio',
};
