import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/cover_art.dart';
import '../../../design/eq_bars.dart';
import '../../../design/pressable.dart';
import '../../../design/stagger.dart';
import '../../../design/toast.dart';
import '../../../design/swap.dart';
import 'hub_models.dart';
import 'hub_widgets.dart';
import '../../../l10n/localization.dart';

/// 「电台」分页：正在收听、收藏、按分类浏览、自定义流地址。
class RadioPane extends StatefulWidget {
  const RadioPane({super.key, required this.data});
  final HubSnapshot data;

  @override
  State<RadioPane> createState() => _RadioPaneState();
}

class _RadioPaneState extends State<RadioPane> {
  int _genre = 0;
  String? _live = 'r1';
  final _favorites = {'r1', 'r2', 'r3'};

  RadioStation? get _current =>
      widget.data.stations.where((s) => s.id == _live).firstOrNull;

  void _tune(RadioStation s) {
    setState(() => _live = _live == s.id ? null : s.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final genres = widget.data.radioGenres;
    final stations = widget.data.stations
        .where((s) => _genre == 0 || s.genre == genres[_genre])
        .toList();
    final favs = widget.data.stations
        .where((s) => _favorites.contains(s.id))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: switch (_current) {
            final s? => StaggerIn(
              order: 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _OnAir(station: s, onStop: () => _tune(s)),
              ),
            ),
            null => const SizedBox(width: double.infinity),
          },
        ),
        StaggerIn(
          order: 1,
          child: HubSection(
            title: context.l10n.favorite,
            top: 24,
            child: SizedBox(
              height: 186,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: favs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) => _FavoriteCard(
                  station: favs[i],
                  live: favs[i].id == _live,
                  onTap: () => _tune(favs[i]),
                ),
              ),
            ),
          ),
        ),
        StaggerIn(
          order: 2,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 10),
            child: Text(
              context.l10n.hubDiscoverRadio,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
                color: c.fg,
              ),
            ),
          ),
        ),
        StaggerIn(
          order: 2,
          child: Padding(
            padding: EdgeInsets.zero,
            child: HubChips(
              labels: [context.l10n.all, ...genres.skip(1)],
              index: _genre,
              onChanged: (i) => setState(() => _genre = i),
            ),
          ),
        ),
        StaggerIn(
          order: 3,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: HubCard(
              inset: 72,
              children: [
                for (final s in stations)
                  _StationRow(
                    station: s,
                    live: s.id == _live,
                    favorite: _favorites.contains(s.id),
                    onTap: () => _tune(s),
                    onFavorite: () => setState(
                      () => _favorites.contains(s.id)
                          ? _favorites.remove(s.id)
                          : _favorites.add(s.id),
                    ),
                  ),
                HubRow(
                  leading: const HubIconTile(icon: Icons.add_link_rounded),
                  title: context.l10n.streamAddress,
                  subtitle: context.l10n.hubStreamFormats(
                    'HTTP / HLS / Icecast / M3U / PLS',
                  ),
                  onTap: () =>
                      showEchoToast(context, context.l10n.addCustomRadioStream),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OnAir extends StatelessWidget {
  const _OnAir({required this.station, required this.onStop});
  final RadioStation station;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = c.tintInk(station.cover.hue);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    HSLColor.fromAHSL(
                      1,
                      station.cover.hue,
                      .45,
                      c.isDark ? .2 : .9,
                    ).toColor(),
                    c.surface,
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 64,
                  child: CoverImage(station.cover, radius: 14),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          HubPill(
                            label: context.l10n.live,
                            color: const Color(0xFFFF453A),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${station.codec} · ${station.region}',
                            style: TextStyle(fontSize: 12, color: c.fg2),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        station.name,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      if (station.nowPlaying case final np?)
                        Text(
                          context.l10n.hubRadioPlayingTrack(np),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: c.fg2),
                        ),
                    ],
                  ),
                ),
                Pressable(
                  scale: .86,
                  onTap: onStop,
                  semanticLabel: context.l10n.hubRadioStop,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.fg,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.stop_rounded, color: c.bg, size: 24),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  const _FavoriteCard({
    required this.station,
    required this.live,
    required this.onTap,
  });
  final RadioStation station;
  final bool live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      child: SizedBox(
        width: 136,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox.square(
              dimension: 136,
              child: Stack(
                children: [
                  Positioned.fill(child: CoverImage(station.cover, radius: 18)),
                  if (live)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.all(7),
                        decoration: const BoxDecoration(
                          color: Color(0x66000000),
                          shape: BoxShape.circle,
                        ),
                        child: const EqBars(playing: true, size: Size(13, 14)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              station.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
            Text(
              '${station.genre} · ${station.codec}',
              maxLines: 1,
              style: TextStyle(fontSize: 12, color: c.fg2),
            ),
          ],
        ),
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.station,
    required this.live,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });
  final RadioStation station;
  final bool live, favorite;
  final VoidCallback onTap, onFavorite;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final listeners = station.listeners;
    return HubRow(
      leading: SizedBox.square(
        dimension: 46,
        child: CoverImage(station.cover, radius: 10),
      ),
      title: station.name,
      subtitle: [
        station.nowPlaying ?? station.region,
        if (listeners != null) context.l10n.listenersCount(listeners),
      ].join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (live)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: EqBars(
                playing: true,
                color: c.tintInk(station.cover.hue),
                size: const Size(13, 14),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: HubPill(label: station.codec),
            ),
          Pressable(
            scale: .8,
            onTap: onFavorite,
            semanticLabel: favorite
                ? context.l10n.unfavorite
                : context.l10n.favorite,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: SwapIcon(
                favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 20,
                color: favorite ? const Color(0xFFFF375F) : c.fg3,
              ),
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}
