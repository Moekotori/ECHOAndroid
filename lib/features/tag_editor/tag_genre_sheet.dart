import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';

/// 选流派：上面输入新流派，下面是曲库里已有的流派，输入时跟着筛选。
/// 返回选中的流派；「清除流派」返回空字符串；关掉返回 null。
Future<String?> showGenreSheet(
  BuildContext context, {
  required String current,
  required List<String> genres,
}) => showEchoSheet<String>(
  context,
  builder: (_) => _GenreSheet(current: current, genres: genres),
);

class _GenreSheet extends StatefulWidget {
  const _GenreSheet({required this.current, required this.genres});
  final String current;
  final List<String> genres;

  @override
  State<_GenreSheet> createState() => _GenreSheetState();
}

class _GenreSheetState extends State<_GenreSheet> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _pick(String value) {
    EchoHaptics.selectionClick(context);
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final typed = _text.text.trim();
    final query = typed.toLowerCase();
    final shown = [
      for (final g in widget.genres)
        if (query.isEmpty || g.toLowerCase().contains(query)) g,
    ];
    final isNew =
        typed.isNotEmpty && !widget.genres.any((g) => g.toLowerCase() == query);
    final current = widget.current.trim();

    Widget row({
      required String label,
      required VoidCallback onTap,
      IconData? icon,
      bool selected = false,
      bool muted = false,
    }) => PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        height: 50,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: muted ? c.fg3 : c.fg2),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: muted ? c.fg2 : c.fg,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check_rounded, size: 21, color: c.fg),
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: SheetFrame(
          title: l.genre,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Container(
                height: 46,
                padding: const EdgeInsets.only(left: 14, right: 4),
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 19, color: c.fg3),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        autofocus: widget.genres.isEmpty,
                        autocorrect: false,
                        textInputAction: TextInputAction.done,
                        inputFormatters: [LengthLimitingTextInputFormatter(60)],
                        onSubmitted: (_) {
                          if (typed.isNotEmpty) _pick(typed);
                        },
                        cursorColor: c.fg,
                        style: TextStyle(fontSize: 15.5, color: c.fg),
                        decoration: InputDecoration.collapsed(
                          hintText: l.tagGenreHint,
                          hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
                        ),
                      ),
                    ),
                    AnimatedOpacity(
                      opacity: _text.text.isEmpty ? 0 : 1,
                      duration: Motion.of(context, Motion.fast),
                      child: Pressable(
                        scale: .85,
                        semanticLabel: l.clearText,
                        onTap: _text.text.isEmpty ? null : _text.clear,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.cancel_rounded,
                            size: 18,
                            color: c.fg3,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  if (isNew)
                    row(
                      label: l.tagGenreUse(typed),
                      icon: Icons.add_rounded,
                      onTap: () => _pick(typed),
                    ),
                  for (final g in shown)
                    row(
                      label: g,
                      selected: g == current,
                      onTap: () => _pick(g),
                    ),
                  if (current.isNotEmpty && typed.isEmpty)
                    row(
                      label: l.tagGenreClear,
                      icon: Icons.backspace_outlined,
                      muted: true,
                      onTap: () => _pick(''),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
