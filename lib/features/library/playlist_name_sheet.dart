import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/motion.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import 'playlist_cover.dart';

/// 给歌单起名或改名的底部抽屉：左边是歌单封面小样，右边直接写名字。
/// [current] 为空是新建，封面是空歌单的样子；改名时传歌单的 [covers]。
/// 返回去掉首尾空白的名称；取消、留空或没有改动时返回 null。
Future<String?> askPlaylistName(
  BuildContext context, {
  String? current,
  String draft = '',
  int maxLength = 128,
  String? sourceName,
  List<CoverArt> covers = const [],
}) => showEchoSheet<String>(
  context,
  builder: (_) => _NameSheet(
    current: current,
    draft: draft,
    covers: covers,
    maxLength: maxLength,
    sourceName: sourceName,
  ),
);

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.current,
    required this.draft,
    required this.covers,
    required this.maxLength,
    required this.sourceName,
  });
  final String draft;
  final int maxLength;
  final String? sourceName;
  final String? current;
  final List<CoverArt> covers;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  String get _initial => widget.current ?? widget.draft;

  // 改名时全选，直接输入就是替换。
  late final _text = TextEditingController(text: _initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: _initial.length);

  String get _value => _text.text.trim();
  bool get _canSave => _value.isNotEmpty && _value != widget.current;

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

  void _save() {
    if (_canSave && ModalRoute.isCurrentOf(context) != false) {
      Navigator.of(context).pop(_value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final creating = widget.current == null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        clipBehavior: Clip.none,
        child: SheetFrame(
          title: creating ? l10n.newPlaylist : l10n.rename,
          note: widget.sourceName,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 56,
                    child: PlaylistCover(covers: widget.covers, radius: 12),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _text,
                          autofocus: true,
                          autocorrect: false,
                          textInputAction: TextInputAction.done,
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(widget.maxLength),
                          ],
                          onSubmitted: (_) => _save(),
                          cursorColor: c.fg,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.2,
                            color: c.fg,
                          ),
                          decoration: InputDecoration.collapsed(
                            hintText: l10n.libraryPlaylistName,
                            hintStyle: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -.2,
                              color: c.fg3,
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        // 写了字，下面这条线从发丝色加深。
                        AnimatedContainer(
                          duration: Motion.of(context, Motion.fast),
                          height: 1,
                          color: _value.isEmpty ? c.hair : c.fg2,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SheetButton(
                    label: l10n.cancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  SheetButton(
                    label: creating ? l10n.playlistCreate : l10n.save,
                    primary: true,
                    onTap: _canSave ? _save : null,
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
