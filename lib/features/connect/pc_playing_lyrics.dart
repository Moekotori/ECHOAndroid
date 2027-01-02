import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyrics_appearance.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_surface.dart';
import '../lyrics/lyrics_view.dart';
import '../lyrics/word_effect.dart';
import '../player/player_sheet.dart';
import '../settings/settings_controller.dart';
import 'pc_lyrics.dart';
import 'remote_controller.dart';
import 'remote_mini_player.dart';

Future<void> showPcPlayingLyrics(
  BuildContext context,
  RemoteController remote,
) {
  final target = remote.sessionKey;
  return showPlayerSheet<void>(
    context,
    title: context.l10n.lyrics,
    tall: true,
    heightFactor: .8,
    listenable: remote,
    subtitleBuilder: (_) =>
        target == remote.sessionKey ? remote.connectedPlayback?.title : null,
    builder: (context) {
      final now = remote.connectedPlayback;
      final media = remote.playingMedia;
      if (target != remote.sessionKey || now == null) {
        return Center(child: Text(context.l10n.remoteConnectionInterrupted));
      }
      return Column(
        children: [
          Expanded(
            child: media == null || !media.canReadLyrics
                ? Center(child: Text(context.l10n.noLyricsForTrack))
                : now.state == 'loading'
                ? const Center(child: CircularProgressIndicator())
                : _PlayingLyrics(
                    key: ObjectKey(media),
                    media: media,
                    remote: remote,
                    now: now,
                  ),
          ),
          if (remote.hasError)
            Text(remote.errorLabel(context.l10n) ?? context.l10n.linkFailure),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: context.l10n.previousTrack,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: remote.canSkip(-1) ? () => remote.skip(-1) : null,
              ),
              IconButton(
                tooltip: now.playing ? context.l10n.pause : context.l10n.play,
                icon: Icon(
                  now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 36,
                ),
                onPressed: remote.busy ? null : remote.toggle,
              ),
              IconButton(
                tooltip: context.l10n.nextTrack,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: remote.canSkip(1) ? () => remote.skip(1) : null,
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _PlayingLyrics extends StatefulWidget {
  const _PlayingLyrics({
    super.key,
    required this.media,
    required this.remote,
    required this.now,
  });
  final LinkPlayingMedia media;
  final RemoteController remote;
  final RemotePlayback now;

  @override
  State<_PlayingLyrics> createState() => _PlayingLyricsState();
}

class _PlayingLyricsState extends State<_PlayingLyrics> {
  final _closed = Completer<void>();
  LyricsClock? _clock;
  bool _failed = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final result = await widget.media.lyrics(abort: _closed.future);
      if (!mounted || widget.remote.playingMedia != widget.media) return;
      final clock = LyricsClock(
        lines: pcLyricsFromResponse(result),
        position: () => widget.remote.position,
      );
      setState(() => _clock = clock);
      _sync();
    } on Object {
      if (mounted && widget.remote.playingMedia == widget.media) {
        setState(() => _failed = true);
      }
    }
  }

  void _sync() {
    _clock?.active = _visible && widget.now.playing;
    _clock?.sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(_PlayingLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _closed.complete();
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: TextButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh),
          label: Text(context.l10n.retry),
        ),
      );
    }
    final clock = _clock;
    if (clock == null) return const Center(child: CircularProgressIndicator());
    if (clock.lines.isEmpty) {
      return Center(child: Text(context.l10n.noLyricsForTrack));
    }
    final settings = context
        .dependOnInheritedWidgetOfExactType<SettingsScope>()
        ?.notifier;
    final look = LyricsAppearance.resolve(
      style: settings?.text(LyricsAppearance.styleKey) ?? '',
    );
    final remote = widget.remote;
    final id = widget.now.playbackId;
    return LyricsView(
      lines: clock.lines,
      clock: clock,
      style: look.style,
      surface: LyricsSurface.fromColors(
        EchoColors.of(context),
        pcCover(widget.now).hue,
      ),
      fontSize: settings?.number('lyricsSize') ?? 24,
      centered: settings?.flag('centerLyrics') ?? false,
      wordHighlight: settings?.flag('wordHighlight') ?? true,
      wordEffect: WordEffect.parse(settings?.text(WordEffect.key) ?? ''),
      showTranslation: settings?.flag('translation') ?? true,
      showPronunciation: settings?.flag('lyricsPronunciation') ?? false,
      translationLanguage: settings?.text('lyricsTranslationLanguage') ?? '',
      onSeek: (position) {
        if (!mounted ||
            id == null ||
            remote.playingMedia != widget.media ||
            remote.connectedPlayback?.playbackId != id) {
          return;
        }
        if (widget.media.paired ||
            remote.connectedDevice?.capabilities['companionPlaybackControls'] ==
                true) {
          remote.seek(position.inMilliseconds, playbackId: id);
        }
      },
    );
  }
}
