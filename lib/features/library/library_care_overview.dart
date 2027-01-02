import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyric_tool_dialog.dart';
import '../settings/settings_rows.dart';
import '../settings/settings_section.dart';
import 'library_care.dart';
import 'library_care_review.dart';
import 'library_sleeve.dart';

/// Selection and primary action stay together while the results below change.
class LibraryActionPanel extends StatelessWidget {
  const LibraryActionPanel({
    super.key,
    required this.title,
    required this.child,
    this.detail,
    this.change,
    this.onChange,
  });
  final String title;
  final String? detail, change;
  final VoidCallback? onChange;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = lyricToolAccent(c);
    return SettingsCard(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                ink.withValues(alpha: .16),
                ink.withValues(alpha: .03),
                ink.withValues(alpha: 0),
              ],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(17, 15, 15, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                              height: 1.23,
                              letterSpacing: -.42,
                              color: c.fg,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (detail != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                detail!,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: c.fg2,
                                ),
                              ),
                            ),
                          if (change != null)
                            TextButton(
                              onPressed: onChange,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                foregroundColor: ink,
                                alignment: Alignment.centerLeft,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(child: Text(change!)),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.unfold_more_rounded,
                                    size: 17,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const LibrarySleeve(),
                  ],
                ),
                const SizedBox(height: 10),
                child,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class LibrarySectionHeading extends StatelessWidget {
  const LibrarySectionHeading(this.title, {super.key, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      5,
      action == null ? 21 : 11,
      5,
      action == null ? 10 : 2,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 16,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: EchoColors.of(context).fg,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class CareChecklist extends StatelessWidget {
  const CareChecklist({super.key, required this.lyricsOnly});
  final bool lyricsOnly;
  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    Widget item(IconData icon, String title, String text) => SettingRowBody(
      leading: Icon(icon, size: 22, color: lyricToolAccent(c)),
      label: title,
      sub: text,
    );
    Widget line() =>
        Divider(height: 1, indent: 52, endIndent: 16, color: c.line);
    return SettingsCard(
      children: [
        if (!lyricsOnly) ...[
          item(Icons.album_outlined, l.careTagsSection, l.careIntroTags),
          line(),
        ],
        item(Icons.lyrics_outlined, l.lyrics, l.careIntroLyrics),
        line(),
        item(Icons.graphic_eq_rounded, l.aiCalibrate, l.careIntroMatch),
        line(),
        item(Icons.shield_outlined, l.careProtection, l.careIntroKeep),
      ],
    );
  }
}

IconData _issueIcon(CareIssue issue) => switch (issue) {
  CareIssue.cover => Icons.image_outlined,
  CareIssue.tags => Icons.sell_outlined,
  CareIssue.duplicate => Icons.copy_all_rounded,
  CareIssue.lyrics => Icons.lyrics_outlined,
  CareIssue.plain => Icons.subject_rounded,
  CareIssue.lines => Icons.graphic_eq_rounded,
  CareIssue.mismatch => Icons.sync_problem_rounded,
  CareIssue.protected => Icons.shield_outlined,
  CareIssue.failed => Icons.error_outline_rounded,
};

/// The values overlap (for example a manually edited song may also lack a
/// cover). Display independent counts rather than adding them into a total.
class CareCategories extends StatelessWidget {
  const CareCategories({
    super.key,
    required this.counts,
    required this.lyricsOnly,
    required this.onSelect,
  });
  final Map<CareIssue, int> counts;
  final bool lyricsOnly;
  final ValueChanged<CareIssue> onSelect;
  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = lyricToolAccent(c);
    final l = context.l10n;
    final issues = [
      CareIssue.lyrics,
      CareIssue.plain,
      CareIssue.lines,
      CareIssue.mismatch,
      if (!lyricsOnly) ...[
        CareIssue.cover,
        CareIssue.tags,
        CareIssue.duplicate,
      ],
      CareIssue.protected,
      CareIssue.failed,
    ];
    Widget category(CareIssue issue) {
      final count = counts[issue] ?? 0;
      final active = count > 0 || issue == CareIssue.mismatch;
      final label = issueName(l, issue);
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey(issue),
          onTap: active ? () => onSelect(issue) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            child: Row(
              children: [
                Icon(_issueIcon(issue), size: 20, color: active ? ink : c.fg3),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      color: active ? c.fg : c.fg2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$count',
                  style: TextStyle(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: active ? ink : c.fg3,
                  ),
                ),
                const SizedBox(width: 5),
                SizedBox(
                  width: 16,
                  child: active
                      ? Icon(
                          Icons.chevron_right_rounded,
                          color: c.fg3,
                          size: 18,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SettingsCard(
      children: [
        for (final issue in issues) ...[
          if (issue != issues.first)
            Divider(height: 1, indent: 48, endIndent: 16, color: c.line),
          category(issue),
        ],
      ],
    );
  }
}
