import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/echo_dialog.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyric_tool_dialog.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_scaffold.dart';
import 'device_playlist_picker.dart';
import 'library_care.dart';
import 'library_care_overview.dart';
import 'library_care_review.dart';

Future<void> openLibraryCare(
  BuildContext context, {
  LocalCollectionParent? parent,
  String? id,
  String? title,
  bool lyricsOnly = false,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => LibraryCarePage(
      parent: parent,
      id: id,
      title: title,
      lyricsOnly: lyricsOnly,
    ),
  ),
);

class LibraryCarePage extends StatefulWidget {
  const LibraryCarePage({
    super.key,
    this.parent,
    this.id,
    this.title,
    this.lyricsOnly = false,
  });
  final LocalCollectionParent? parent;
  final String? id, title;
  final bool lyricsOnly;
  @override
  State<LibraryCarePage> createState() => _CarePageState();
}

class _CarePageState extends State<LibraryCarePage> {
  late LibraryCare care;
  String? scope;
  bool model = false, review = false;
  CareIssue? filter;
  CareResult? tab;

  @override
  void initState() {
    super.initState();
    scope = widget.title;
    care = _new(widget.parent, widget.id);
    _model();
  }

  LibraryCare _new(LocalCollectionParent? parent, String? id) => LibraryCare(
    parent,
    id,
    onChanged: (id) {
      CoverImage.invalidateLocal(id);
      LibraryCare.writes.add(id);
    },
  );
  Future<void> _model() async {
    try {
      final ready =
          await const LocalLibraryFiles().lyricAlignmentStatus() == 'ready';
      if (mounted) setState(() => model = ready);
    } on Exception {
      /* Offline catalog checks remain available. */
    }
  }

  @override
  void dispose() {
    care.dispose();
    super.dispose();
  }

  Future<void> _scope() async {
    if (!await _discard() || !mounted) return;
    final picked = await pickLocalPlaylist(
      context,
      trackIds: const [],
      allowCreate: false,
      header: context.l10n.careScope,
    );
    if (!mounted || picked?.id == null) return;
    _switch(
      LocalCollectionParent.playlist,
      picked!.id,
      picked.row?.title ?? context.l10n.playlists,
    );
  }

  void _switch(LocalCollectionParent? parent, String? id, String? title) {
    care.dispose();
    setState(() {
      scope = title;
      filter = null;
      review = false;
      tab = null;
      care = _new(parent, id);
    });
  }

  Future<bool> _confirm(String title, String note, String action) async =>
      await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(note),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
  Future<bool> _discard() async {
    if (!care.reviews.any((r) => r.choices.isNotEmpty)) return true;
    final l = context.l10n;
    return _confirm(l.libraryCare, l.careDiscard, l.resume);
  }

  Future<void> _prepare() async {
    if (!await _discard() || !mounted) return;
    final l = context.l10n;
    final online = SettingsScope.maybeOf(context)?.flag('onlineLyrics') == true;
    // An empty mismatch list means no vocal check has run yet. Start that
    // check on the selected collection instead of preparing an empty review.
    final issue =
        filter == CareIssue.mismatch && (care.counts[filter] ?? 0) == 0
        ? null
        : filter;
    final count = issue == null
        ? care.rows.length
        : care.rows.where((row) => row.issues.contains(issue)).length;
    bool tags = issue == CareIssue.tags,
        cover = issue == CareIssue.cover,
        search =
            online &&
            (issue == CareIssue.lyrics || issue == CareIssue.mismatch),
        fill =
            model &&
            !tags &&
            !cover &&
            filter != CareIssue.mismatch &&
            (issue != CareIssue.lyrics || online),
        calibrate = model && filter == CareIssue.mismatch;
    final options = await showEchoDialog<CareOptions>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final result = CareOptions(
            tags: tags,
            cover: cover,
            online: search,
            fill: fill,
            calibrate: calibrate,
          );
          Widget check(String title, bool value, ValueChanged<bool>? set) =>
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(title, style: const TextStyle(fontSize: 15)),
                visualDensity: VisualDensity.compact,
                value: value,
                onChanged: set == null
                    ? null
                    : (v) => update(() => set(v == true)),
              );
          return LyricToolDialog(
            icon: Icons.playlist_add_check_rounded,
            title: l.carePrepare,
            subtitle: [
              if (issue != null) issueName(l, issue),
              l.careScopeReview(count),
            ].join(' · '),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!widget.lyricsOnly) ...[
                  check(l.careEnrichTags, tags, (v) => tags = v),
                  check(l.careEnrichCover, cover, (v) => cover = v),
                ],
                check(
                  l.careFindLyrics,
                  search,
                  online ? (v) => search = v : null,
                ),
                check(l.aiTiming, fill, model ? (v) => fill = v : null),
                check(
                  l.aiCalibrate,
                  calibrate,
                  model ? (v) => calibrate = v : null,
                ),
                const SizedBox(height: 8),
                if (!online) Text(l.careOnlineOff),
                if (!model) Text(l.aiInstallFirst),
                if (tags || cover || search) Text(l.careNetwork),
                const SizedBox(height: 10),
                Text(l.careNotice),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.cancel),
              ),
              FilledButton(
                onPressed: count > 0 && result.enabled
                    ? () => Navigator.pop(context, result)
                    : null,
                child: Text(l.carePrepare),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || options == null) return;
    setState(() {
      review = true;
      tab = null;
    });
    await care.prepare(options, issue: issue);
  }

  Future<void> _saveAll() async {
    final l = context.l10n;
    final selected = {
      for (final r in care.reviews)
        if (r.result == CareResult.ready) r: r.choices.first,
    };
    if (selected.isEmpty ||
        !await _confirm(l.careSaveAll(selected.length), l.careNotice, l.save) ||
        !mounted) {
      return;
    }
    setState(() => tab = null);
    await care.save(selected);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = EchoColors.of(context);
    final ink = lyricToolAccent(colors);
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(21, 9, 21, 2),
      child: Text(
        text,
        style: TextStyle(color: colors.fg2, fontSize: 13, height: 1.55),
      ),
    );

    return ListenableBuilder(
      listenable: care,
      builder: (context, _) {
        final working = care.running;
        final saved = care.reviews
            .where((e) => e.result == CareResult.ready)
            .length;
        final results = care.reviews
            .where((e) => tab == null || e.result == tab)
            .toList();
        final filtered = filter == null
            ? const <CareTrack>[]
            : care.rows.where((r) => r.issues.contains(filter)).toList();
        Future<void> scan() async {
          if (!await _discard() || !mounted) return;
          setState(() {
            review = false;
            filter = null;
          });
          await care.scan();
        }

        final canPrepare =
            care.scanned &&
            !care.partial &&
            care.rows.isNotEmpty &&
            (filter == null ||
                filter == CareIssue.mismatch ||
                (care.counts[filter] ?? 0) > 0 &&
                    filter != CareIssue.failed &&
                    filter != CareIssue.duplicate);
        final filled = FilledButton.styleFrom(
          backgroundColor: ink,
          foregroundColor: ink.computeLuminance() > .38
              ? const Color(0xff1d1a36)
              : Colors.white,
          minimumSize: const Size(44, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        );
        Widget pair(Widget a, Widget b) => LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < 285 ||
                MediaQuery.textScalerOf(context).scale(14) > 17) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [b, const SizedBox(height: 8), a],
              );
            }
            return Row(
              children: [
                Expanded(flex: 4, child: a),
                const SizedBox(width: 10),
                Expanded(flex: 6, child: b),
              ],
            );
          },
        );
        Widget actions() {
          if (working) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        care.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: colors.fg),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      l.careProgress(care.done, care.total),
                      style: TextStyle(fontSize: 13, color: ink),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    color: ink,
                    backgroundColor: colors.surfaceHigh,
                    value: care.total == 0
                        ? null
                        : (care.done / care.total).clamp(0, 1),
                  ),
                ),
                const SizedBox(height: 16),
                pair(
                  OutlinedButton(onPressed: care.cancel, child: Text(l.cancel)),
                  FilledButton.icon(
                    onPressed: care.pause,
                    style: filled,
                    icon: Icon(
                      care.paused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      size: 18,
                    ),
                    label: Text(care.paused ? l.resume : l.pause),
                  ),
                ),
              ],
            );
          }
          if (!canPrepare) {
            return FilledButton.icon(
              style: filled,
              onPressed: scan,
              icon: const Icon(Icons.manage_search_rounded, size: 21),
              label: Text(care.scanned ? l.careCheckAgain : l.careScan),
            );
          }
          return pair(
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
              ),
              onPressed: scan,
              child: Text(l.careCheckAgain, textAlign: TextAlign.center),
            ),
            FilledButton(
              onPressed: _prepare,
              style: filled,
              child: Text(l.carePrepare, textAlign: TextAlign.center),
            ),
          );
        }

        void clearCategory() => setState(() => filter = null);
        final showingCategory = filter != null && !review && !working;
        return PopScope(
          canPop: !showingCategory,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && showingCategory) clearCategory();
          },
          child: Material(
            type: MaterialType.transparency,
            child: LargeTitleScaffold(
              title: widget.lyricsOnly ? l.aiBatch : l.libraryCare,
              onBack: showingCategory
                  ? clearCategory
                  : () => Navigator.maybePop(context),
              slivers: [
                SliverList.list(
                  children: [
                    if (!review || working)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: LibraryActionPanel(
                          title: scope ?? l.localLibrary,
                          detail: care.scanned || care.rows.isNotEmpty
                              ? l.trackCount(care.rows.length)
                              : null,
                          change: widget.parent == null && !working
                              ? l.careScope
                              : null,
                          onChange: working ? null : _scope,
                          child: actions(),
                        ),
                      ),
                    if (!working) ...[
                      if (care.failed) note(l.careFailed),
                      if (care.partial) note(l.carePartial),
                      if (care.stopped) note(l.careCancelled),
                      if (!review) ...[
                        if (widget.parent == null && care.parent != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: TextButton.icon(
                                icon: const Icon(
                                  Icons.library_music_outlined,
                                  size: 18,
                                ),
                                label: Text(l.localLibrary),
                                onPressed: () async {
                                  if (await _discard() && mounted) {
                                    _switch(null, null, null);
                                  }
                                },
                              ),
                            ),
                          ),
                        if (care.changed)
                          note(l.careRecheck)
                        else if (!care.scanned)
                          note(l.careStillLocal),
                        if (care.reviews.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() => review = true),
                            child: Text(l.careReviewTitle),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!care.scanned) ...[
                                LibrarySectionHeading(l.careChecklist),
                                CareChecklist(lyricsOnly: widget.lyricsOnly),
                              ] else if (!showingCategory) ...[
                                LibrarySectionHeading(l.careSummary),
                                CareCategories(
                                  counts: care.counts,
                                  lyricsOnly: widget.lyricsOnly,
                                  onSelect: (value) =>
                                      setState(() => filter = value),
                                ),
                              ] else
                                LibrarySectionHeading(
                                  issueName(l, filter!),
                                  action: TextButton.icon(
                                    onPressed: clearCategory,
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    label: Text(l.careAll),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (filter == CareIssue.duplicate)
                          note(l.careDuplicateHint),
                        if (care.scanned &&
                            (filter == CareIssue.mismatch || filter == null))
                          note(l.careMismatchHint),
                      ] else ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => setState(() => review = false),
                                child: Text(l.careScan),
                              ),
                              if (saved > 0)
                                FilledButton(
                                  onPressed: _saveAll,
                                  child: Text(l.careSaveAll(saved)),
                                ),
                              if (care.hasMore)
                                OutlinedButton(
                                  onPressed: () async {
                                    if (!await _discard() || !mounted) return;
                                    setState(() => tab = null);
                                    await care.nextPage();
                                  },
                                  child: Text(l.careNext),
                                ),
                            ],
                          ),
                        ),
                        note(l.careNotice),
                        if (care.reviews.isEmpty) note(l.careNoChanges),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              for (final r in CareResult.values)
                                if (care.reviews.any((e) => e.result == r))
                                  FilterChip(
                                    label: Text(
                                      '${resultName(l, r)}  ${care.reviews.where((e) => e.result == r).length}',
                                    ),
                                    selected: tab == r,
                                    onSelected: (yes) =>
                                        setState(() => tab = yes ? r : null),
                                  ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
                if (!working && review)
                  SliverList.builder(
                    itemCount: results.length,
                    itemBuilder: (context, i) =>
                        CareReviewTile(care, results[i]),
                  ),
                if (!working && !review && filter == CareIssue.duplicate)
                  SliverList.builder(
                    itemCount: care.groups.length,
                    itemBuilder: (context, i) {
                      final group = care.groups[i];
                      return ListTile(
                        title: Text(group.first.track.title),
                        subtitle: Text(
                          [
                            for (final row in group)
                              [
                                row.track.artist,
                                row.track.folder,
                                row.track.fileName ?? row.track.album,
                                '${row.track.duration.inSeconds}s',
                              ].nonNulls.join(' · '),
                          ].join('\n'),
                        ),
                      );
                    },
                  )
                else if (!working && !review && filter != null)
                  SliverList.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, i) {
                      final row = filtered[i];
                      return ListTile(
                        title: Text(row.track.title),
                        subtitle: Text(
                          [
                            row.track.artist,
                            for (final issue in row.issues) issueName(l, issue),
                          ].join(' · '),
                        ),
                      );
                    },
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 70)),
              ],
            ),
          ),
        );
      },
    );
  }
}
