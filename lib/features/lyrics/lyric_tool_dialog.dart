import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';

Color lyricToolAccent(EchoColors colors) =>
    colors.accent ??
    (colors.isDark ? const Color(0xffbebaff) : const Color(0xff5e52b0));

/// Shared layout for single-track and batch lyrics tools. Long previews scroll
/// independently so the confirm and cancel actions remain in reach.
class LyricToolDialog extends StatelessWidget {
  const LyricToolDialog({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
    required this.content,
    required this.actions,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = lyricToolAccent(c);
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 360;
    final horizontal = compact ? 16.0 : 21.0;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      clipBehavior: Clip.antiAlias,
      backgroundColor: c.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 21,
        vertical: 20,
      ),
      child: Theme(
        data: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            primary: ink,
            onPrimary: ink.computeLuminance() > .38
                ? const Color(0xff1e1b35)
                : Colors.white,
          ),
          dividerColor: c.line,
        ),
        child: SizedBox(
          width: 415,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          ink.withValues(alpha: .11),
                          ink.withValues(alpha: 0),
                        ],
                        stops: const [0, .57],
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        22,
                        horizontal,
                        8,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: ink.withValues(alpha: .13),
                                  shape: BoxShape.circle,
                                ),
                                child: SizedBox.square(
                                  dimension: 43,
                                  child: Icon(icon, color: ink, size: 23),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Semantics(
                                      header: true,
                                      child: Text(
                                        title,
                                        style: TextStyle(
                                          color: c.fg,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          height: 1.26,
                                        ),
                                      ),
                                    ),
                                    if (subtitle case final text?)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          text,
                                          style: TextStyle(
                                            color: c.fg2,
                                            fontSize: 13,
                                            height: 1.38,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          DefaultTextStyle.merge(
                            style: TextStyle(
                              color: c.fg2,
                              fontSize: 14,
                              height: 1.5,
                            ),
                            child: content,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 9, horizontal, 16),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LyricTimingPreview extends StatelessWidget {
  const LyricTimingPreview(this.lines, {super.key});
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = lyricToolAccent(c);
    Widget row(String line) {
      final stop = line.indexOf(']  ');
      if (!line.startsWith('[') || stop < 0) return Text(line);
      final stamp = line.substring(1, stop);
      final text = line.substring(stop + 3);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: LayoutBuilder(
          builder: (context, box) {
            final time = Text(
              stamp,
              style: TextStyle(
                color: ink,
                fontSize: 12,
                height: 1.5,
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: FontWeight.w600,
              ),
            );
            final words = Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.fg, fontSize: 14, height: 1.45),
            );
            if (box.maxWidth < 230 ||
                MediaQuery.textScalerOf(context).scale(14) > 17) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [time, words],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                time,
                const SizedBox(width: 12),
                Expanded(child: words),
              ],
            );
          },
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
      decoration: BoxDecoration(
        color: c.fg.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, line) in lines.indexed) ...[
            if (index != 0) Divider(height: 1, color: c.line),
            row(line),
          ],
        ],
      ),
    );
  }
}
