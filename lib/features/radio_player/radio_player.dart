import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/pressable.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../player/player_glyphs.dart';
import 'radio_deck.dart';
import 'radio_decor.dart';
import 'radio_sheets.dart';

/// 旧版 ECHO Android 电台详情的版式，使用 Flutter 当前的电台会话。
class RadioPlayer extends StatelessWidget {
  const RadioPlayer({
    super.key,
    required this.deck,
    required this.onClose,
    required this.onCast,
    required this.onSleep,
    required this.onMore,
  });

  final RadioDeck deck;
  final VoidCallback onClose, onCast, onSleep, onMore;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: deck,
    builder: (context, _) {
      final dark = EchoColors.of(context).isDark;
      final colors = _radioColors(dark);
      final l10n = context.l10n;
      final channels = deck.channels;
      final index = deck.current;
      final channel = index < 0 ? null : channels[index];

      void tune(int i) {
        HapticFeedback.selectionClick();
        deck.tune(i);
      }

      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Material(
          color: colors.background,
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _TopBar(
                        colors: colors,
                        favorite: channel?.favorite,
                        onClose: onClose,
                        onCast: onCast,
                        onFavorite: () {
                          HapticFeedback.lightImpact();
                          deck.toggleFavorite();
                        },
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(26, 12, 26, 8),
                        child: _RadioLayout(
                          station: _StationHeader(
                            channel: channel,
                            number: index + 1,
                            colors: colors,
                          ),
                          program: Column(
                            children: [
                              _Program(
                                deck: deck,
                                channel: channel,
                                colors: colors,
                              ),
                              SizedBox(
                                height: .5,
                                width: double.infinity,
                                child: ColoredBox(color: colors.rule),
                              ),
                              _ListeningActions(
                                colors: colors,
                                sleepMinutes: deck.sleepMinutes,
                                onSleep: onSleep,
                              ),
                            ],
                          ),
                          controls: [
                            _Transport(
                              colors: colors,
                              playing:
                                  deck.status == RadioStatus.live ||
                                  deck.status == RadioStatus.tuning,
                              onPrevious: index > 0
                                  ? () => tune(index - 1)
                                  : null,
                              onNext: index >= 0 && index < channels.length - 1
                                  ? () => tune(index + 1)
                                  : null,
                              onToggle: deck.toggle,
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: _TextAction(
                                    label: l10n.myStations,
                                    icon: PlayerGlyph(
                                      PlayerGlyphKind.queue,
                                      color: colors.ink,
                                    ),
                                    color: colors.ink,
                                    onTap: () => showRadioStationList(
                                      context,
                                      channels: channels,
                                      current: index,
                                      hue:
                                          channel?.hue ?? CoverTint.of(context),
                                      onPick: tune,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: _TextAction(
                                    label: l10n.playbackSettings,
                                    icon: PlayerGlyph(
                                      PlayerGlyphKind.more,
                                      color: colors.ink,
                                    ),
                                    color: colors.ink,
                                    onTap: onMore,
                                    alignEnd: true,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

typedef _RadioColors = ({
  Color background,
  Color ink,
  Color muted,
  Color accent,
  Color rule,
});

_RadioColors _radioColors(bool dark) => dark
    ? (
        background: const Color(0xFF181B22),
        ink: const Color(0xFFF4EFEA),
        muted: const Color(0xFFB8B2B7),
        accent: const Color(0xFFD7A5B6),
        rule: const Color(0xFF68616C),
      )
    : (
        background: const Color(0xFFFAF7F2),
        ink: const Color(0xFF242830),
        muted: const Color(0xFF77646B),
        accent: const Color(0xFF78364B),
        rule: const Color(0xFFB49A9F),
      );

class _RadioLayout extends StatelessWidget {
  const _RadioLayout({
    required this.station,
    required this.program,
    required this.controls,
  });

  final Widget station, program;
  final List<Widget> controls;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(16) / 16,
      );
      final wide =
          box.maxWidth >= 488 * scale &&
          (box.maxWidth >= 668 * scale ||
              (box.maxWidth > box.maxHeight && box.maxHeight < 540));
      Widget scroll(List<Widget> children, {required double gap}) =>
          SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                spacing: gap,
                children: children,
              ),
            ),
          );

      if (wide) {
        return Row(
          children: [
            Expanded(child: SingleChildScrollView(child: station)),
            const SizedBox(width: 32),
            Expanded(child: scroll([program, ...controls], gap: 0)),
          ],
        );
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 508),
          child: scroll([station, program, ...controls], gap: 5),
        ),
      );
    },
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.colors,
    required this.favorite,
    required this.onClose,
    required this.onCast,
    required this.onFavorite,
  });

  final _RadioColors colors;
  final bool? favorite;
  final VoidCallback onClose, onCast, onFavorite;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SizedBox(
      height: 52,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 96),
            child: Text(
              l10n.radio,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.ink,
                fontFamily: radioSans,
                fontSize: 15,
              ),
            ),
          ),
          Row(
            children: [
              _GlyphButton(
                PlayerGlyphKind.close,
                color: colors.ink,
                label: l10n.closePlayer,
                onTap: onClose,
              ),
              const Spacer(),
              if (favorite case final liked?)
                _GlyphButton(
                  liked ? PlayerGlyphKind.heartFilled : PlayerGlyphKind.heart,
                  color: liked ? colors.accent : colors.ink,
                  label: liked ? l10n.unfavorite : l10n.favorite,
                  onTap: onFavorite,
                ),
              _GlyphButton(
                PlayerGlyphKind.cast,
                color: colors.ink,
                label: l10n.playTo,
                onTap: onCast,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StationHeader extends StatelessWidget {
  const _StationHeader({
    required this.channel,
    required this.number,
    required this.colors,
  });

  final RadioChannel? channel;
  final int number;
  final _RadioColors colors;

  @override
  Widget build(BuildContext context) {
    final channel = this.channel;
    if (channel == null) return const SizedBox.shrink();
    final frequency = channel.frequency;
    final host = channel.host;
    final subtitle = host != null && host.isNotEmpty ? host : channel.genre;
    final band = frequency == null ? 'STREAM' : 'FM';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CH ${number.toString().padLeft(2, '0')} · $band',
          style: TextStyle(
            color: colors.accent,
            fontFamily: radioSans,
            fontSize: 11,
            letterSpacing: 3.5,
          ),
        ),
        const SizedBox(height: 3),
        LayoutBuilder(
          builder: (context, box) {
            final style = DefaultTextStyle.of(context).style.copyWith(
              color: colors.ink,
              fontFamily: radioSerif,
              fontWeight: FontWeight.w500,
              fontSize: 68,
              letterSpacing: -1,
              height: 1,
            );
            final measure = TextPainter(
              text: TextSpan(text: channel.name, style: style),
              textScaler: MediaQuery.textScalerOf(context),
              textDirection: Directionality.of(context),
              maxLines: 1,
            )..layout();
            final size = measure.width > box.maxWidth
                ? (68 * box.maxWidth / measure.width).clamp(28.0, 68.0)
                : 68.0;
            measure.dispose();
            return Text(
              channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(fontSize: size),
            );
          },
        ),
        if (subtitle.isNotEmpty)
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.muted,
              fontFamily: radioSerif,
              fontSize: 25,
              height: 1.12,
            ),
          ),
        if (frequency != null) ...[
          const SizedBox(height: 24),
          RadioBandScale(
            frequency: double.parse(frequency),
            accent: colors.accent,
            labelColor: colors.muted,
          ),
          const SizedBox(height: 3),
          Semantics(
            label: 'FM $frequency MHz',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  flex: 8,
                  child: FittedBox(
                    alignment: AlignmentDirectional.centerStart,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      frequency,
                      style: TextStyle(
                        color: colors.accent,
                        fontFamily: radioSerif,
                        fontSize: 98,
                        height: .92,
                        letterSpacing: -2,
                        fontFeatures: const [FontFeature.liningFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'FM',
                  style: TextStyle(
                    color: colors.accent,
                    fontFamily: radioSerif,
                    fontSize: 20,
                  ),
                ),
                const Spacer(),
                Text(
                  'MHz',
                  style: TextStyle(
                    color: colors.muted,
                    fontFamily: radioSans,
                    fontSize: 10,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          height: .5,
          width: double.infinity,
          child: ColoredBox(color: colors.rule),
        ),
      ],
    );
  }
}

class _Program extends StatelessWidget {
  const _Program({
    required this.deck,
    required this.channel,
    required this.colors,
  });

  final RadioDeck deck;
  final RadioChannel? channel;
  final _RadioColors colors;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final entries = deck.onAir;
    final now = entries.firstOrNull;
    final status = deck.status;
    final label = switch (status) {
      RadioStatus.live => l10n.live,
      RadioStatus.paused => l10n.livePaused,
      RadioStatus.tuning => l10n.connectingToStation,
      RadioStatus.failed => l10n.radioSignalLost,
    };
    final live = status == RadioStatus.live;
    final statusColor = live ? colors.accent : colors.muted;
    final rate = deck.sampleRateHz;
    final stream = [
      if (channel?.codec case final codec? when codec.trim().isNotEmpty)
        codec.trim().toUpperCase(),
      if (rate != null && rate > 0)
        '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz',
    ].join(' · ');
    final secondary = TextStyle(
      color: colors.muted,
      fontFamily: radioSans,
      fontSize: 13,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (now != null) ...[
            Text(
              now.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.ink,
                fontFamily: radioSerif,
                fontWeight: FontWeight.w500,
                fontSize: 25,
                height: 1.16,
              ),
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(l10n.radioOnAirSince(clockTime(now.at)), style: secondary),
                if (entries.length > 1)
                  Pressable(
                    onTap: () => showRadioOnAirLog(
                      context,
                      station: channel?.name ?? '',
                      entries: entries,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: 1,
                        child: Text(l10n.radioOnAirLog, style: secondary),
                      ),
                    ),
                  ),
              ],
            ),
            if (entries.length > 1)
              Text(
                l10n.radioOnAirBefore(entries[1].title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: secondary,
              ),
          ],
          const SizedBox(height: 8),
          RadioProgramWave(color: statusColor.withValues(alpha: .82)),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(top: 4, right: 10),
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(label, style: secondary.copyWith(color: statusColor)),
                    if (live || status == RadioStatus.paused)
                      _Listened(deck: deck, ticking: live, style: secondary),
                  ],
                ),
              ),
              if (stream.isNotEmpty)
                Flexible(
                  child: Text(
                    stream,
                    style: secondary,
                    textAlign: TextAlign.end,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 只有收听时间每秒刷新。
class _Listened extends StatefulWidget {
  const _Listened({
    required this.deck,
    required this.ticking,
    required this.style,
  });

  final RadioDeck deck;
  final bool ticking;
  final TextStyle style;

  @override
  State<_Listened> createState() => _ListenedState();
}

class _ListenedState extends State<_Listened> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Listened old) {
    super.didUpdateWidget(old);
    if (old.ticking != widget.ticking) _sync();
  }

  void _sync() {
    _timer?.cancel();
    _timer = widget.ticking
        ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}))
        : null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.deck.listened;
    String two(int v) => v.toString().padLeft(2, '0');
    final minutes = two(duration.inMinutes % 60);
    final seconds = two(duration.inSeconds % 60);
    final time = duration.inHours > 0
        ? '${duration.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
    return Text(context.l10n.radioListened(time), style: widget.style);
  }
}

class _ListeningActions extends StatelessWidget {
  const _ListeningActions({
    required this.colors,
    required this.sleepMinutes,
    required this.onSleep,
  });

  final _RadioColors colors;
  final int sleepMinutes;
  final VoidCallback onSleep;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tint = sleepMinutes > 0 ? colors.accent : colors.ink;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(Icons.headphones_outlined, color: colors.ink, size: 26),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    l10n.internetRadio,
                    style: TextStyle(
                      color: colors.ink,
                      fontFamily: radioSans,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(width: .5, height: 32, color: colors.rule),
          Expanded(
            child: _TextAction(
              label: l10n.sleepTimer,
              caption: sleepMinutes > 0
                  ? l10n.radioSleepMinutes(sleepMinutes)
                  : null,
              icon: Icon(Icons.schedule_outlined, color: tint, size: 24),
              color: tint,
              onTap: onSleep,
              alignEnd: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.colors,
    required this.playing,
    required this.onPrevious,
    required this.onNext,
    required this.onToggle,
  });

  final _RadioColors colors;
  final bool playing;
  final VoidCallback? onPrevious, onNext;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SizedBox(
      height: 88,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _GlyphButton(
            PlayerGlyphKind.previous,
            color: colors.ink,
            label: l10n.radioPreviousStation,
            onTap: onPrevious,
            size: PlayerGlyphSize.skip,
            touch: 56,
          ),
          _GlyphButton(
            playing ? PlayerGlyphKind.pause : PlayerGlyphKind.play,
            color: colors.accent,
            label: playing ? l10n.pause : l10n.play,
            onTap: onToggle,
            size: PlayerGlyphSize.primary,
            touch: 72,
          ),
          _GlyphButton(
            PlayerGlyphKind.next,
            color: colors.ink,
            label: l10n.radioNextStation,
            onTap: onNext,
            size: PlayerGlyphSize.skip,
            touch: 56,
          ),
        ],
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
    this.caption,
    this.alignEnd = false,
  });

  final String label;
  final String? caption;
  final Widget icon;
  final Color color;
  final VoidCallback onTap;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: caption == null ? label : '$label · $caption',
    child: ExcludeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisAlignment: alignEnd
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              icon,
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontFamily: radioSans,
                        fontSize: 14,
                      ),
                    ),
                    if (caption case final caption?)
                      Text(
                        caption,
                        style: TextStyle(
                          color: color,
                          fontFamily: radioSans,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _GlyphButton extends StatelessWidget {
  const _GlyphButton(
    this.kind, {
    required this.color,
    required this.onTap,
    required this.label,
    this.size = PlayerGlyphSize.secondary,
    this.touch = 48,
  });

  final PlayerGlyphKind kind;
  final Color color;
  final VoidCallback? onTap;
  final String label;
  final double size, touch;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: touch,
      child: Center(
        child: Swap(
          pop: true,
          child: PlayerGlyph(
            kind,
            key: ValueKey(kind),
            size: size,
            color: onTap == null ? color.withValues(alpha: .25) : color,
          ),
        ),
      ),
    ),
  );
}
