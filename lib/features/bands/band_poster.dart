import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/page_activity.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../artist_info/artist_info.dart';
import '../artist_info/artist_info_client.dart';
import 'band_labels.dart';
import 'band_library.dart';

Future<void> openBandSource(BuildContext context, String url) async {
  if (Uri.tryParse(url)?.scheme != 'https') return;
  if (!await const ExternalLinks().open(url) && context.mounted) {
    showEchoToast(context, context.l10n.linkOpenFailed);
  }
}

/// One active lookup and only mounted poster requests in the waiting list.
/// An offscreen page can't enqueue an entire directory on MusicBrainz.
class _Photos {
  static final cache = <String, ArtistPortraitSource?>{};
  static final pending = <_BandPosterState>{};
  static bool busy = false;

  static Future<void> fetch() async {
    if (busy) return;
    busy = true;
    try {
      while (pending.isNotEmpty) {
        final tile = pending.first;
        pending.remove(tile);
        if (!tile.mounted || !tile.active) continue;
        final band = tile.widget.row.band;
        final locale = Localizations.localeOf(tile.context).languageCode;
        bool active() => tile.active && tile.widget.row.band.id == band.id;
        try {
          if (!cache.containsKey(band.id)) {
            final source = await ArtistInfoClient.instance.bandPortrait(
              band.name,
              band.mbid,
              locale,
              active,
            );
            if (!active()) continue;
            if (cache.length >= 96) cache.remove(cache.keys.first);
            cache[band.id] = source;
          }
          if (active()) tile.show(cache[band.id]);
        } on Exception {
          // Keep the local cover. A failed network request is not a negative match.
        }
      }
    } finally {
      busy = false;
    }
  }
}

class BandPoster extends StatefulWidget {
  const BandPoster({
    super.key,
    required this.row,
    this.matched,
    this.online = false,
    this.onTap,
    this.onLineup,
    this.onLongPress,
    this.featured = false,
  });
  final BandRow row;
  final String? matched;
  final bool online, featured;
  final VoidCallback? onTap, onLineup, onLongPress;

  @override
  State<BandPoster> createState() => _BandPosterState();
}

class _BandPosterState extends State<BandPoster> with PageActivity {
  ArtistPortraitSource? photo;
  Timer? _delay;
  bool get active => mounted && pageActive && widget.online;

  @override
  void onPageActivityChanged(bool active) => _schedule();

  @override
  void didUpdateWidget(BandPoster old) {
    super.didUpdateWidget(old);
    if (widget.row.band.id != old.row.band.id || widget.online != old.online) {
      _schedule();
    }
  }

  void _schedule() {
    _delay?.cancel();
    _Photos.pending.remove(this);
    final id = widget.row.band.id;
    photo = active ? _Photos.cache[id] : null;
    if (!active || _Photos.cache.containsKey(id)) return;
    _delay = Timer(const Duration(milliseconds: 380), () {
      if (!active) return;
      _Photos.pending.add(this);
      unawaited(_Photos.fetch());
    });
  }

  void show(ArtistPortraitSource? source) {
    if (active && source != null) setState(() => photo = source);
  }

  @override
  void dispose() {
    _delay?.cancel();
    _Photos.pending.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final row = widget.row;
    final band = row.band;
    final primary = widget.featured;
    final caption = bandCaption(l, band);
    final category = bandCategoryLabel(l, band.category);
    final subtitle = [category, if (caption.isNotEmpty) caption].join(' · ');
    final lineup = widget.onLineup;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final fullLabel = primary && scale <= 1.3;
    final inset = primary ? 16.0 : 11.0;
    final showMatch = widget.matched?.trim().isNotEmpty == true;
    final count = row.count > 0 ? l.trackCount(row.count) : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Pressable(
            semanticLabel: [
              band.name,
              ?widget.matched,
              subtitle,
              ?count,
            ].join(' · '),
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: ExcludeSemantics(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (row.cover case final cover?)
                    CoverImage(cover, radius: 0, border: false)
                  else
                    _Monogram(band.name),
                  if (photo case final p?)
                    Image.network(
                      p.image.toString(),
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.35),
                      cacheWidth: 640,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x1F060913),
                          Color(0x02060913),
                          Color(0x74060913),
                          Color(0xED060913),
                        ],
                        stops: [0, .26, .63, 1],
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      inset,
                      inset,
                      inset,
                      inset + 2,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (count != null)
                          Align(
                            alignment: Alignment.centerRight,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0x99090b15),
                                borderRadius: BorderRadius.circular(30),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.music_note_rounded,
                                      color: Colors.white,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 3),
                                    Flexible(
                                      child: Text(
                                        count,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        const Spacer(),
                        if (showMatch)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.search_rounded,
                                  color: Colors.white,
                                  size: 15,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    widget.matched!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.5,
                                      height: 1.2,
                                      shadows: [
                                        Shadow(
                                          color: Colors.black54,
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Text(
                          band.name,
                          maxLines: showMatch && !primary ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: primary ? 26 : 19,
                            fontWeight: FontWeight.w800,
                            height: 1.14,
                            letterSpacing: -.45,
                            shadows: const [
                              Shadow(color: Colors.black38, blurRadius: 7),
                            ],
                          ),
                        ),
                        SizedBox(height: lineup == null ? 5 : 9),
                        Padding(
                          padding: EdgeInsets.only(
                            right: lineup == null
                                ? 0
                                : fullLabel
                                ? 50 + 54 * scale
                                : 48 + 14 * scale,
                          ),
                          child: Text(
                            lineup != null && !fullLabel ? category : subtitle,
                            maxLines: primary ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xEEFFFFFF),
                              fontSize: 12,
                              height: 1.3,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (lineup != null)
            Positioned(
              bottom: 0,
              right: 0,
              child: Pressable(
                onTap: lineup,
                semanticLabel: '${band.name} · ${l.bandLineup} · $caption',
                child: ExcludeSemantics(
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: 48,
                      minWidth: 48,
                    ),
                    alignment: Alignment.bottomRight,
                    padding: EdgeInsets.fromLTRB(6, 6, inset - 2, inset - 3),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x30FFFFFF),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.groups_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              fullLabel
                                  ? l.bandLineup
                                  : '${band.members.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                height: 1.3,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (photo case final p?)
            Positioned(
              top: 4,
              left: 4,
              child: IconButton(
                icon: const Icon(
                  Icons.image_outlined,
                  color: Colors.white,
                  size: 20,
                ),
                tooltip: l.artistPortraitSource,
                onPressed: () => openBandSource(context, p.credit.toString()),
              ),
            ),
        ],
      ),
    );
  }
}

class _Monogram extends StatelessWidget {
  const _Monogram(this.name);
  final String name;
  static final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
  static const _tints = [
    (0xff203358, 0xff8994db),
    (0xff48253b, 0xffe4937c),
    (0xff183640, 0xff67ada8),
    (0xff392653, 0xffb88ed4),
    (0xff324352, 0xffd3ac74),
    (0xff273859, 0xff69acd9),
  ];
  @override
  Widget build(BuildContext context) {
    final hash = name.runes.fold(0, (h, n) => (h * 31 + n) & 0x7fffffff);
    final (dark, light) = _tints[hash % _tints.length];
    final words = _word.allMatches(name).take(2).map((m) => m[0]!).toList();
    final letters = words.length == 2
        ? words.map((w) => w.characters.first).join()
        : (words.firstOrNull ?? name).characters.take(2).join();
    final direction = hash.isEven ? 1.0 : -1.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-direction, .8),
          end: Alignment(direction, -1),
          colors: [Color(dark), Color(light)],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-direction, -.55),
            end: Alignment(direction, .55),
            colors: const [
              Color(0x00FFFFFF),
              Color(0x21FFFFFF),
              Color(0x00FFFFFF),
              Color(0x00FFFFFF),
              Color(0x19FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0, .28, .28, .68, .68, 1],
          ),
        ),
        child: Align(
          alignment: const Alignment(0, -.65),
          child: FractionallySizedBox(
            heightFactor: .4,
            widthFactor: .72,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Text(
                letters.toUpperCase(),
                maxLines: 1,
                style: const TextStyle(
                  color: Color(0xB8FFFFFF),
                  fontSize: 80,
                  letterSpacing: -3,
                  height: 1,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
