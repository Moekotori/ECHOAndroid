import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/pressable.dart';
import '../../../design/stagger.dart';
import '../../../design/swap.dart';
import '../../../design/toast.dart';
import 'hub_models.dart';
import 'hub_widgets.dart';
import '../../../l10n/localization.dart';
import '../../../design/glass.dart';

/// 「播客」分页：搜索或 RSS、继续收听、订阅、最新单集。
class PodcastPane extends StatefulWidget {
  const PodcastPane({super.key, required this.data});
  final HubSnapshot data;

  @override
  State<PodcastPane> createState() => _PodcastPaneState();
}

class _PodcastPaneState extends State<PodcastPane> {
  String? _playing;
  String? _show;
  String _term = '';

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final eps = widget.data.episodes;
    final resume = eps.isEmpty
        ? null
        : eps.firstWhere(
            (e) => e.progress > 0 && e.progress < 1,
            orElse: () => eps.first,
          );
    final list = eps
        .where(
          (e) =>
              (_show == null || e.show.id == _show) &&
              (_term.isEmpty ||
                  e.title.toLowerCase().contains(_term) ||
                  e.show.name.toLowerCase().contains(_term) ||
                  e.show.author.toLowerCase().contains(_term)),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggerIn(
          order: 0,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              height: 42,
              decoration: BoxDecoration(
                color: c.fg.withValues(alpha: .07),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(Icons.search_rounded, size: 19, color: c.fg3),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      onChanged: (value) =>
                          setState(() => _term = value.trim().toLowerCase()),
                      cursorColor: c.fg,
                      style: TextStyle(fontSize: 15.5, color: c.fg),
                      decoration: InputDecoration.collapsed(
                        hintText: context.l10n.searchEpisodes,
                        hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
                      ),
                    ),
                  ),
                  Pressable(
                    scale: .86,
                    onTap: () => showEchoToast(
                      context,
                      context.l10n.importOpmlSubscriptions,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'OPML',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: c.fg2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (resume != null && _term.isEmpty)
          StaggerIn(
            order: 1,
            child: HubSection(
              title: context.l10n.continueListening,
              top: 22,
              child: _ResumeCard(
                episode: resume,
                playing: _playing == resume.id,
                onToggle: () => setState(
                  () => _playing = _playing == resume.id ? null : resume.id,
                ),
              ),
            ),
          ),
        StaggerIn(
          order: 2,
          child: HubSection(
            title: context.l10n.subscribe,
            trailing: Text(
              context.l10n.showsCount(widget.data.shows.length),
              style: TextStyle(fontSize: 13, color: c.fg2),
            ),
            child: SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: widget.data.shows.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) {
                  final s = widget.data.shows[i];
                  return _ShowTile(
                    show: s,
                    selected: _show == s.id,
                    dimmed: _show != null && _show != s.id,
                    onTap: () =>
                        setState(() => _show = _show == s.id ? null : s.id),
                  );
                },
              ),
            ),
          ),
        ),
        StaggerIn(
          order: 3,
          child: HubSection(
            title: _show == null
                ? context.l10n.latestEpisodes
                : context.l10n.episodes,
            top: 18,
            trailing: _show == null
                ? null
                : HubButton(
                    label: context.l10n.all,
                    onTap: () => setState(() => _show = null),
                  ),
            child: HubCard(
              inset: 16,
              children: [
                if (list.isEmpty)
                  ListTile(title: Text(context.l10n.noMatchingEpisodes)),
                for (final e in list)
                  _EpisodeRow(
                    episode: e,
                    playing: _playing == e.id,
                    onToggle: () => setState(
                      () => _playing = _playing == e.id ? null : e.id,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({
    required this.episode,
    required this.playing,
    required this.onToggle,
  });
  final PodcastEpisode episode;
  final bool playing;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.tintInk(episode.show.cover.hue);
    final left = episode.duration - episode.played;
    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 22,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 76,
            child: CoverImage(episode.show.cover, radius: 14),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  episode.show.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  episode.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: episode.progress,
                          minHeight: 3,
                          color: ink,
                          backgroundColor: c.fg.withValues(alpha: .1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.timeRemaining(
                        context.l10n.formatMinutes(left.inMinutes),
                      ),
                      style: TextStyle(fontSize: 11.5, color: c.fg2),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Pressable(
            scale: .86,
            onTap: onToggle,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: c.fg, shape: BoxShape.circle),
              child: SwapIcon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: c.bg,
                size: 26,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShowTile extends StatelessWidget {
  const _ShowTile({
    required this.show,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });
  final PodcastShow show;
  final bool selected, dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: dimmed ? .4 : 1,
        child: SizedBox(
          width: 96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 96,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(child: CoverImage(show.cover, radius: 16)),
                    if (show.unplayed > 0)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 20),
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.fg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.bg, width: 2),
                          ),
                          child: Text(
                            '${show.unplayed}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: c.bg,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              Text(
                show.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: c.fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.episode,
    required this.playing,
    required this.onToggle,
  });
  final PodcastEpisode episode;
  final bool playing;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final done = episode.progress >= 1;
    final started = episode.progress > 0 && !done;
    final ink = c.tintInk(episode.show.cover.hue);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 52,
            child: CoverImage(episode.show.cover, radius: 10),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${episode.show.name} · ${episode.published}',
                  style: TextStyle(fontSize: 12, color: c.fg2),
                ),
                const SizedBox(height: 2),
                Text(
                  episode.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: done ? c.fg3 : c.fg,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Pressable(
                      scale: .9,
                      onTap: onToggle,
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: c.fg.withValues(alpha: .08),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SwapIcon(
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 17,
                              color: ink,
                            ),
                            const SizedBox(width: 3),
                            if (started) ...[
                              SizedBox(
                                width: 22,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: LinearProgressIndicator(
                                    value: episode.progress,
                                    minHeight: 3,
                                    color: ink,
                                    backgroundColor: c.fg.withValues(
                                      alpha: .15,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              done
                                  ? context.l10n.finishedListening
                                  : started
                                  ? context.l10n.timeRemaining(
                                      context.l10n.formatMinutes(
                                        (episode.duration - episode.played)
                                            .inMinutes,
                                      ),
                                    )
                                  : context.l10n.formatMinutes(
                                      episode.duration.inMinutes,
                                    ),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.fg2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      episode.downloaded
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                      size: 20,
                      color: episode.downloaded ? c.fg2 : c.fg3,
                    ),
                    const SizedBox(width: 14),
                    Icon(Icons.more_horiz_rounded, size: 20, color: c.fg3),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
