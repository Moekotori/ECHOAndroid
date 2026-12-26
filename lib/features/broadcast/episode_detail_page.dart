import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/page_surface.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../player/player_controller.dart';
import 'podcast_tiles.dart';

/// 一集播客的详情：封面、节目名与标题、收听进度、播放和标记，以及单集介绍。
///
/// 已听状态改在本页，节目页在返回后安静刷新列表。
class EpisodeDetailPage extends StatefulWidget {
  const EpisodeDetailPage({
    super.key,
    required this.library,
    required this.feed,
    required this.episode,
  });

  final BroadcastLibrary library;
  final PodcastFeed feed;
  final PodcastEpisode episode;

  @override
  State<EpisodeDetailPage> createState() => _EpisodeDetailPageState();
}

class _EpisodeDetailPageState extends State<EpisodeDetailPage> {
  static const _bar = 52.0;

  final _scroll = ScrollController();
  final _frost = FrostController();
  final _offset = ValueNotifier<double>(0);
  late bool _played = widget.episode.played;
  bool _marking = false;

  PodcastEpisode get _episode => widget.episode;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _offset.value = _scroll.offset;
      _frost.update(_scroll.offset);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _frost.dispose();
    _offset.dispose();
    super.dispose();
  }

  Future<void> _play({bool restart = false}) async {
    final player = PlayerScope.read(context);
    if (!restart &&
        player.track?.id == _episode.id &&
        !player.ended &&
        (!_played || player.playing || player.buffering)) {
      player.toggle(selectPhone: true);
      return;
    }
    // 先告诉播放器要播什么，原生回报前标题和节目封面就能显示。
    player.expectBroadcast(episodeTrack(_episode, widget.feed));
    try {
      await player.startLocal(
        () => widget.library.playEpisode(_episode.id, restart: restart),
      );
      if (restart && _played && mounted) setState(() => _played = false);
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.episodePlaybackFailed);
    }
  }

  Future<void> _togglePlayed() async {
    if (_marking) return;
    setState(() => _marking = true);
    try {
      await widget.library.markPlayed(_episode.id, !_played);
      if (mounted) {
        setState(() => _played = !_played);
      }
    } catch (_) {
      if (mounted) showEchoToast(context, context.l10n.podcastRefreshFailed);
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  Future<void> _openWebsite(String url) async {
    final opened = await const ExternalLinks().open(url);
    if (!opened && mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }

  Future<void> _options() async {
    final website = _episode.website;
    final choice = await showActionSheet<String>(
      context,
      title: _episode.title,
      rows: [
        ('restart', Icons.replay_rounded, context.l10n.playFromBeginning),
        if (website != null)
          ('web', Icons.open_in_new_rounded, context.l10n.openEpisodePage),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'restart':
        await _play(restart: true);
      case 'web' when website != null:
        await _openWebsite(website);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final cover = math.min(width - 150, 230.0);
    final player = PlayerScope.of(context);
    final active = player.track?.id == _episode.id;
    final duration = active && player.duration > Duration.zero
        ? player.duration
        : _episode.duration;
    final position = active ? player.position : _episode.position;
    final notes = _episode.description;
    return PageSurface(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: pad.top + _bar + 8)),
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 0,
                    child: _Cover(
                      url: _episode.artwork ?? widget.feed.artwork,
                      size: cover,
                      offset: _offset,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 1,
                    child: _Heading(
                      show: widget.feed.title,
                      title: _episode.title,
                      meta: _meta(context, duration),
                      onShow: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 2,
                    child: _Progress(
                      position: position,
                      duration: duration,
                      visible:
                          !_played &&
                          duration > Duration.zero &&
                          (active || position > Duration.zero),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: _primaryButton(context, player, active),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _ActionButton(
                              icon: _played
                                  ? Icons.remove_done_rounded
                                  : Icons.done_all_rounded,
                              label: _played
                                  ? context.l10n.markUnfinished
                                  : context.l10n.markFinished,
                              busy: _marking,
                              onTap: _marking ? null : _togglePlayed,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (notes.isNotEmpty)
                  SliverToBoxAdapter(
                    child: StaggerIn(
                      order: 4,
                      child: _Notes(
                        text: notes,
                        website: _episode.website,
                        onWebsite: _openWebsite,
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 24)),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: FrostedBar(
                frost: _frost,
                child: Padding(
                  padding: EdgeInsets.only(top: pad.top),
                  child: SizedBox(
                    height: _bar,
                    child: Row(
                      children: [
                        const SizedBox(width: 4),
                        EchoIconButton(
                          icon: Icons.chevron_left_rounded,
                          iconSize: 32,
                          label: context.l10n.back,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        Expanded(
                          child: ValueListenableBuilder<double>(
                            valueListenable: _offset,
                            builder: (context, y, child) => Opacity(
                              opacity: ((y - cover - 40) / 26).clamp(0.0, 1.0),
                              child: child,
                            ),
                            child: Text(
                              _episode.title,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.2,
                                color: c.fg,
                              ),
                            ),
                          ),
                        ),
                        EchoIconButton(
                          icon: Icons.more_horiz_rounded,
                          label: context.l10n.optionsForItem(_episode.title),
                          onTap: _options,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 主按钮随状态变化：正在播放为暂停；暂停中为继续；听完为从头播放；
  /// 听过一部分为继续收听；没听过为播放。
  Widget _primaryButton(
    BuildContext context,
    PlayerController player,
    bool active,
  ) {
    final l10n = context.l10n;
    final busy = active && player.buffering;
    final (icon, label, restart) = switch (()) {
      _ when active && player.playing => (
        Icons.pause_rounded,
        l10n.pause,
        false,
      ),
      _ when active && !player.ended && !_played => (
        Icons.play_arrow_rounded,
        l10n.resume,
        false,
      ),
      _ when _played => (Icons.replay_rounded, l10n.playFromBeginning, true),
      _ when _episode.position > Duration.zero => (
        Icons.play_arrow_rounded,
        l10n.continueListening,
        false,
      ),
      _ => (Icons.play_arrow_rounded, l10n.play, false),
    };
    return _ActionButton(
      icon: icon,
      label: label,
      primary: true,
      busy: busy,
      onTap: () => _play(restart: restart),
    );
  }

  String _meta(BuildContext context, Duration duration) {
    final l10n = context.l10n;
    final locale = l10n.intlLocale;
    return [
      if (_episode.published case final date?)
        date.year == DateTime.now().year
            ? DateFormat.MMMd(locale).format(date)
            : DateFormat.yMMMd(locale).format(date),
      if (duration > Duration.zero)
        l10n.formatMinutes(((duration.inSeconds + 59) ~/ 60).clamp(1, 1 << 30)),
      if (_played) l10n.finishedListening,
    ].join(' · ');
  }
}

/// 封面：单集有自己的图用单集图，否则用节目图。上滑时略缩小并淡出。
class _Cover extends StatelessWidget {
  const _Cover({required this.url, required this.size, required this.offset});

  final String? url;
  final double size;
  final ValueNotifier<double> offset;

  @override
  Widget build(BuildContext context) => Center(
    child: ValueListenableBuilder<double>(
      valueListenable: offset,
      builder: (context, y, child) {
        final scale = y < 0
            ? 1 + math.min(-y, 160) / 700
            : 1 - (y / size).clamp(0.0, 1.0) * .1;
        final fade = 1 - (y / (size * 1.1)).clamp(0.0, 1.0) * .7;
        return Opacity(
          opacity: fade,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x47000000),
              blurRadius: 40,
              spreadRadius: -14,
              offset: Offset(0, 22),
            ),
          ],
        ),
        child: PodcastCover(url: url, size: size, radius: 18),
      ),
    ),
  );
}

/// 节目名（点按回到节目页）、单集标题和日期时长。
class _Heading extends StatelessWidget {
  const _Heading({
    required this.show,
    required this.title,
    required this.meta,
    required this.onShow,
  });

  final String show, title, meta;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
      child: Column(
        children: [
          Pressable(
            scale: .95,
            onTap: onShow,
            semanticLabel: show,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(
                show,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: c.fg2,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -.4,
              height: 1.3,
              color: c.fg,
            ),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              meta,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: c.fg3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 收听进度：细线加两端的已听时间和剩余时间。没开始听或已听完时收起。
class _Progress extends StatelessWidget {
  const _Progress({
    required this.position,
    required this.duration,
    required this.visible,
  });

  final Duration position, duration;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(
      fontSize: 11.5,
      color: c.fg3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final value = duration > Duration.zero
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final left = duration - position;
    return AnimatedSize(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.emphasized,
      alignment: Alignment.topCenter,
      child: !visible
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(36, 18, 36, 0),
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: value,
                      minHeight: 3,
                      color: c.fg,
                      backgroundColor: c.fg.withValues(alpha: .1),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Text(formatDuration(position), style: style),
                      const Spacer(),
                      Text(
                        '-${formatDuration(left.isNegative ? Duration.zero : left)}',
                        style: style,
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// 单集介绍：可选中复制的正文；超过八行先收起，点「展开」看全文。
class _Notes extends StatefulWidget {
  const _Notes({
    required this.text,
    required this.website,
    required this.onWebsite,
  });

  final String text;
  final String? website;
  final ValueChanged<String> onWebsite;

  @override
  State<_Notes> createState() => _NotesState();
}

class _NotesState extends State<_Notes> {
  static const _collapsedLines = 8;
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(fontSize: 15, height: 1.65, color: c.fg2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.episodeNotes,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -.2,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final painter = TextPainter(
                text: TextSpan(text: widget.text, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: _collapsedLines,
              )..layout(maxWidth: box.maxWidth);
              final long = painter.didExceedMaxLines;
              painter.dispose();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedSize(
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.emphasized,
                    alignment: Alignment.topCenter,
                    child: SelectableText(
                      widget.text,
                      style: style,
                      maxLines: long && !_open ? _collapsedLines : null,
                    ),
                  ),
                  if (long)
                    Pressable(
                      scale: .95,
                      onTap: () => setState(() => _open = !_open),
                      semanticLabel: _open
                          ? context.l10n.collapse
                          : context.l10n.expand,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 4),
                        child: Text(
                          _open ? context.l10n.collapse : context.l10n.expand,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.fg,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          if (widget.website case final url?)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Pressable(
                scale: .96,
                onTap: () => widget.onWebsite(url),
                semanticLabel: context.l10n.openEpisodePage,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.open_in_new_rounded, size: 17, color: c.fg2),
                    const SizedBox(width: 6),
                    Text(
                      context.l10n.openEpisodePage,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.fg2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 两枚主操作，与专辑页、节目页的按钮同一种外观。
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary, busy;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = primary ? c.bg : c.fg;
    return Pressable(
      scale: .95,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: primary ? c.fg : c.fg.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.fast),
          child: Row(
            key: ValueKey((label, busy)),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: ink),
                )
              else
                Icon(icon, size: 21, color: ink),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
