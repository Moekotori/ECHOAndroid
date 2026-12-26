import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/page_surface.dart';
import '../../design/pressable.dart';
import '../../design/rise_swap.dart';
import '../../l10n/localization.dart';
import '../home/section_header.dart';
import 'band_directory.dart';
import 'band_labels.dart';
import 'band_library.dart';
import 'band_member_icon.dart';
import 'band_poster.dart';
import 'band_sheet.dart';

typedef BandArtistOpener = void Function(BuildContext context, String name);

void openBandProfile(
  BuildContext context,
  BandRow row, {
  required BandDirectory directory,
  BandArtistOpener? onArtist,
  bool online = false,
  bool noSongs = false,
  String? matched,
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => Material(
        type: MaterialType.transparency,
        child: _Profile(
          row: row,
          directory: directory,
          onArtist: onArtist,
          online: online,
          noSongs: noSongs,
          matched: matched,
        ),
      ),
    ),
  );
}

class _Profile extends StatefulWidget {
  const _Profile({
    required this.row,
    required this.directory,
    this.onArtist,
    required this.online,
    required this.noSongs,
    this.matched,
  });
  final BandRow row;
  final BandDirectory directory;
  final BandArtistOpener? onArtist;
  final bool online;
  final bool noSongs;
  final String? matched;
  @override
  State<_Profile> createState() => _ProfileState();
}

enum _Section { members, former, touring, year, characters, recordings }

class _ProfileState extends State<_Profile> {
  late final _match = band.memberForLabel(widget.matched);
  late bool _tour =
      _match?.touring == true && band.touring < band.members.length;
  int _year = 0;
  final _collapsed = <_Section>{};
  bool _pastTitle = false;
  Band get band => widget.row.band;

  void _toggle(_Section section) => setState(() {
    if (!_collapsed.remove(section)) _collapsed.add(section);
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final split = band.touring > 0 && band.touring < band.members.length;
    final members = [
      for (final m in band.members)
        if ((!split || m.touring == _tour) && (_year == 0 || m.activeIn(_year)))
          m,
    ];
    // In a year view everyone who played in that year belongs together.
    // Otherwise keep former members in their own section, with a search
    // match and its section first. Never mutate the shared directory order.
    final groupByStatus = _year == 0 && !_tour;
    final formerFirst =
        groupByStatus &&
        members.isNotEmpty &&
        (members.every((m) => m.former) ||
            _match?.former == true && members.contains(_match));
    final first = [
      for (final m in members)
        if (!groupByStatus || m.former == formerFirst) m,
    ];
    final match = _match;
    if (match != null && first.remove(match)) first.insert(0, match);
    final other = [
      if (groupByStatus)
        for (final m in members)
          if (m.former != formerFirst) m,
    ];
    // Search can swap the order of member groups. Keep each fold with its
    // group, and keep the year filter independent of the regular lineup.
    final mainSection = _year != 0
        ? _Section.year
        : _tour
        ? _Section.touring
        : formerFirst
        ? _Section.former
        : _Section.members;
    final otherSection = formerFirst ? _Section.members : _Section.former;
    final height =
        184 *
        (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(
          1.0,
          double.infinity,
        );
    final heading = _pastTitle
        ? band.name
        : band.members.isEmpty
        ? l.libraryBands
        : l.bandLineup;
    final source =
        band.source ??
        (band.id.startsWith('Q')
            ? 'https://www.wikidata.org/wiki/${band.id}'
            : null);
    Widget fact(IconData icon, String title, String text) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, color: c.fg2, size: 17),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$title  ',
                      style: TextStyle(color: c.fg2),
                    ),
                    TextSpan(text: text),
                  ],
                ),
                style: TextStyle(color: c.fg, fontSize: 14, height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
    return PageSurface(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Row(
              children: [
                EchoIconButton(
                  icon: Icons.chevron_left_rounded,
                  iconSize: 32,
                  label: l.back,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: RiseSwap(
                    value: heading,
                    child: Text(
                      heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.fg,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (source != null)
                  EchoIconButton(
                    icon: Icons.open_in_new_rounded,
                    label: l.source,
                    onTap: () => openBandSource(context, source),
                  ),
                const SizedBox(width: 6),
              ],
            ),
            Expanded(
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (event) {
                  if (event.depth != 0 || event.metrics.axis != Axis.vertical) {
                    return false;
                  }
                  final past = event.metrics.pixels > height - 40;
                  if (past != _pastTitle) setState(() => _pastTitle = past);
                  return false;
                },
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                        child: SizedBox(
                          height: height,
                          child: BandPoster(
                            row: widget.row,
                            online: widget.online,
                            featured: true,
                          ),
                        ),
                      ),
                    ),
                    if (widget.noSongs)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                          child: Text(
                            l.bandNoSongs,
                            style: TextStyle(color: c.fg3, fontSize: 13),
                          ),
                        ),
                      ),
                    if (band.projects.isNotEmpty)
                      fact(
                        Icons.auto_awesome_outlined,
                        l.bandProject,
                        band.projects.map((p) => p.first).join(' · '),
                      ),
                    if (band.city case final city? when band.members.isNotEmpty)
                      fact(Icons.place_outlined, l.bandHomeCity, city),
                    if (band.members.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: _selector(split, first.length, mainSection),
                      ),
                      if (members.isEmpty)
                        SliverToBoxAdapter(
                          child: Center(
                            child: TextButton(
                              onPressed: () => setState(() => _year = 0),
                              child: Text(l.bandAllYears),
                            ),
                          ),
                        ),
                      if (!_collapsed.contains(mainSection))
                        _rows(first, split),
                      if (other.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 10, 2),
                            child: _heading(
                              formerFirst ? l.artistMembers : l.bandFormer,
                              other.length,
                              section: otherSection,
                            ),
                          ),
                        ),
                        if (!_collapsed.contains(otherSection))
                          _rows(other, split),
                      ],
                    ],
                    if (band.aliases.isNotEmpty)
                      fact(
                        Icons.alternate_email_rounded,
                        l.bandAliases,
                        band.aliases.join(' · '),
                      ),
                    if (band.parts.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: SectionHeader(
                          title: l.bandCharacters,
                          expanded: !_collapsed.contains(_Section.characters),
                          onToggle: () => _toggle(_Section.characters),
                        ),
                      ),
                      if (!_collapsed.contains(_Section.characters))
                        for (final part in band.parts)
                          SliverToBoxAdapter(
                            child: ListTile(
                              title: Text(part.role),
                              subtitle: Text(
                                'CV · ${part.actor}\n${l.bandVocal} · ${part.singer}',
                              ),
                            ),
                          ),
                    ],
                    if (band.sessions.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: SectionHeader(
                          title: l.bandRecordings,
                          expanded: !_collapsed.contains(_Section.recordings),
                          onToggle: () => _toggle(_Section.recordings),
                        ),
                      ),
                      if (!_collapsed.contains(_Section.recordings))
                        for (final session in band.sessions)
                          SliverToBoxAdapter(
                            child: ListTile(
                              title: Text(session.album),
                              subtitle: Text(
                                session.credits
                                    .map((r) => '${r.$1} · ${r.$2}')
                                    .join('\n'),
                              ),
                              trailing: const Icon(
                                Icons.open_in_new_rounded,
                                size: 18,
                              ),
                              onTap: () =>
                                  openBandSource(context, session.source),
                            ),
                          ),
                    ],
                    for (final account in band.accounts)
                      SliverToBoxAdapter(
                        child: ListTile(
                          leading: const Icon(Icons.link_rounded),
                          title: Text(
                            account.replaceFirst('https://', ''),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => openBandSource(context, account),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: MediaQuery.paddingOf(context).bottom + 36,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rows(List<BandMember> members, bool split) => SliverList.builder(
    itemCount: members.length,
    itemBuilder: (context, i) => _memberRow(members[i], split),
  );

  Widget _heading(
    String title,
    int count, {
    required _Section section,
    VoidCallback? onSelect,
  }) {
    final c = EchoColors.of(context);
    final selected = onSelect == null;
    final foldable = selected && count > 0;
    final expanded = !_collapsed.contains(section);
    return Semantics(
      expanded: foldable ? expanded : null,
      child: Pressable(
        scale: .98,
        onTap: onSelect ?? (foldable ? () => _toggle(section) : null),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 18,
                    color: selected ? c.fg : c.fg3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 7),
                Text(
                  '$count',
                  style: TextStyle(
                    color: c.fg3,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (foldable) ...[
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: expanded ? 0 : -.25,
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.emphasized,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: c.fg3,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _selector(bool split, int count, _Section section) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final primary = section == _Section.former ? l.bandFormer : l.artistMembers;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 2),
      child: Row(
        children: [
          Expanded(
            child: !split
                ? _heading(primary, count, section: section)
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final touring in [false, true])
                          Semantics(
                            selected: touring == _tour,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 15),
                              child: _heading(
                                touring ? l.bandTour : primary,
                                count,
                                section: section,
                                onSelect: touring != _tour
                                    ? () => setState(() {
                                        _tour = touring;
                                        _year = 0;
                                      })
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (band.years.isNotEmpty)
            PopupMenuButton<int>(
              tooltip: l.bandAllYears,
              initialValue: _year,
              onSelected: (value) => setState(() {
                _year = value;
                _collapsed.remove(_Section.year);
              }),
              itemBuilder: (_) => [
                PopupMenuItem(value: 0, child: Text(l.bandAllYears)),
                for (final y in band.years)
                  PopupMenuItem(value: y, child: Text('$y')),
              ],
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: Row(
                  children: [
                    Text(
                      _year == 0 ? l.bandAllYears : '$_year',
                      style: TextStyle(color: c.fg2, fontSize: 13.5),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: c.fg2,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _memberRow(BandMember m, bool split) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final role = bandRole(l, m);
    final secondary = [
      ?m.character,
      if (role.isNotEmpty) m.profile ? '${l.bandProfileRole} · $role' : role,
      if (m.former && (_year != 0 || _tour)) l.bandFormer,
      if (m.touring && !split) l.bandTour,
      if (m.years case final years? when years.isNotEmpty) years,
    ];
    final related = widget.directory
        .groupsOf(m)
        .where((g) => g != band)
        .toList();
    final showMore =
        widget.onArtist != null ||
        m.aliases.isNotEmpty ||
        m.characterAliases.isNotEmpty ||
        related.isNotEmpty ||
        m.id?.startsWith('Q') == true;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minTileHeight: 62,
      visualDensity: const VisualDensity(vertical: -2),
      horizontalTitleGap: 12,
      leading: BandMemberIcon(member: m, highlight: m == _match),
      title: Text(
        m.name,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: c.fg,
        ),
      ),
      subtitle: secondary.isEmpty
          ? null
          : Text(
              secondary.join(' · '),
              style: TextStyle(color: c.fg2, fontSize: 13, height: 1.4),
            ),
      trailing: showMore
          ? Icon(Icons.chevron_right_rounded, color: c.fg3, size: 20)
          : null,
      onTap: showMore ? () => _member(m, related) : null,
    );
  }

  Future<void> _member(BandMember member, List<Band> related) async {
    final l = context.l10n;
    final result = await showBandSheet<Object>(
      context,
      title: member.name,
      leading: Center(child: BandMemberIcon(member: member)),
      note: [
        band.name,
        bandRole(l, member),
        ?member.years,
      ].where((value) => value.isNotEmpty).join(' · '),
      action: member.id?.startsWith('Q') == true
          ? IconButton(
              tooltip: l.source,
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => openBandSource(
                context,
                'https://www.wikidata.org/wiki/${member.id}',
              ),
            )
          : null,
      rows: (context) => [
        if (member.aliases.isNotEmpty)
          ListTile(
            title: Text(l.bandAliases),
            subtitle: Text(member.aliases.join(' · ')),
          ),
        if (member.character case final role?)
          ListTile(
            title: Text(role),
            subtitle: member.characterAliases.isEmpty
                ? null
                : Text(member.characterAliases.join(' · ')),
            trailing: widget.onArtist == null
                ? null
                : const Icon(Icons.chevron_right_rounded),
            onTap: widget.onArtist == null
                ? null
                : () => Navigator.pop(context, role),
          ),
        if (widget.onArtist != null)
          ListTile(
            leading: const Icon(Icons.person_outline_rounded),
            title: Text(l.goToArtist),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.pop(context, member.name),
          ),
        if (related.isNotEmpty) ...[
          SectionHeader(title: l.bandRelated),
          for (final group in related)
            ListTile(
              title: Text(group.name),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(context, group),
            ),
        ],
      ],
    );
    if (!mounted) return;
    if (result is String) widget.onArtist?.call(context, result);
    if (result is Band) {
      openBandProfile(
        context,
        BandRow(result),
        directory: widget.directory,
        online: widget.online,
        onArtist: widget.onArtist,
      );
    }
  }
}
