import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../home/section_header.dart';
import 'band_directory.dart';
import 'band_labels.dart';
import 'band_library.dart';
import 'band_matches.dart';
import 'band_profile.dart';
import 'band_sheet.dart';

/// Manual choices affect the local wall only. Files, tags and artists stay put.
Future<void> showBandActions(
  BuildContext context,
  String artist,
  BandDirectory directory,
  BandMatches matches,
) async {
  final l = context.l10n;
  final canonical = directory.identify(artist)?.name ?? artist;
  final band = matches.resolve(directory, artist);
  final result = await showBandSheet<int>(
    context,
    title: artist,
    rows: (context) => [
      ListTile(
        leading: Icon(
          band == null ? Icons.group_add_outlined : Icons.group_remove_outlined,
        ),
        title: Text(band == null ? l.bandMark : l.bandRemove),
        onTap: () => Navigator.pop(context, band == null ? 1 : -1),
      ),
      if (matches.choice(canonical) != null ||
          (matches.online && directory.identify(artist) == null))
        ListTile(
          leading: const Icon(Icons.refresh_rounded),
          title: Text(
            matches.choice(canonical) != null ? l.bandReset : l.bandRetry,
          ),
          onTap: () => Navigator.pop(context, 0),
        ),
    ],
  );
  if (result == null || !context.mounted) return;
  try {
    await matches.choose(canonical, result == 0 ? null : result == 1);
    if (context.mounted) {
      showEchoToast(context, switch (result) {
        1 => l.bandMark,
        -1 => l.bandRemove,
        _ => l.bandReset,
      });
    }
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}

class ArtistBands extends StatefulWidget {
  const ArtistBands({
    super.key,
    required this.name,
    this.onArtist,
    this.includeLocal = true,
    this.count = 0,
    this.cover,
  });
  final String name;
  final BandArtistOpener? onArtist;
  final bool includeLocal;
  final int count;
  final CoverArt? cover;
  @override
  State<ArtistBands> createState() => _ArtistBandsState();
}

class _ArtistBandsState extends State<ArtistBands>
    with AutomaticKeepAliveClientMixin {
  late final _data = (BandDirectory.load(), BandMatches.load()).wait;
  bool _expanded = true;

  // On a linked PC the artist header is the first row of a lazy list.
  @override
  bool get wantKeepAlive => true;

  @override
  void didUpdateWidget(ArtistBands oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name ||
        oldWidget.includeLocal != widget.includeLocal) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null) return const SizedBox.shrink();
        final (directory, matches) = data;
        return ListenableBuilder(
          listenable: matches,
          builder: (context, _) {
            final band = widget.includeLocal
                ? matches.resolve(directory, widget.name)
                : directory.identify(widget.name);
            final l = context.l10n;
            final related = band == null
                ? directory.related(widget.name)
                : [band];
            if (related.isEmpty) return const SizedBox.shrink();
            void open(Band group) => openBandProfile(
              context,
              BandRow(
                group,
                count: band == null ? 0 : widget.count,
                cover: band == null ? null : widget.cover,
              ),
              directory: directory,
              onArtist: widget.onArtist,
              online: widget.includeLocal && matches.online,
            );

            return Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeader(
                    title: band == null ? l.bandRelated : l.bandLineup,
                    expanded: _expanded,
                    onToggle: () => setState(() => _expanded = !_expanded),
                    action: band == null ? null : l.all,
                    onAction: band == null ? null : () => open(band),
                  ),
                  AnimatedSize(
                    alignment: Alignment.topCenter,
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.emphasized,
                    child: !_expanded
                        ? const SizedBox(width: double.infinity)
                        : Column(
                            children: [
                              for (final group in related)
                                _preview(
                                  group,
                                  band == null,
                                  () => open(group),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _preview(Band group, bool related, VoidCallback onTap) {
    final c = EchoColors.of(context);
    final summary = Text(
      [
        bandCategoryLabel(context.l10n, group.category),
        if (group.members.isEmpty) ?group.city,
        for (final member in group.members.take(5)) member.name,
      ].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: c.fg2, fontSize: 14, height: 1.45),
    );
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Icon(Icons.groups_outlined, color: c.fg2),
      title: related
          ? Text(
              group.name,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            )
          : summary,
      subtitle: related ? summary : null,
      trailing: related ? const Icon(Icons.chevron_right_rounded) : null,
      onTap: onTap,
    );
  }
}

class ArtistBandMenu extends StatelessWidget {
  const ArtistBandMenu(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) => EchoIconButton(
    icon: Icons.more_horiz_rounded,
    label: context.l10n.artistOptions,
    onTap: () async {
      final (directory, matches) = await (
        BandDirectory.load(),
        BandMatches.load(),
      ).wait;
      if (context.mounted) {
        await showBandActions(context, name, directory, matches);
      }
    },
  );
}
