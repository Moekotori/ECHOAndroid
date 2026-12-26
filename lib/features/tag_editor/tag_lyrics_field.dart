import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../lyrics/formats/lyrics_parser.dart';
import 'lyrics_preview.dart';
import 'tag_lyrics_editor.dart';
import 'tag_draft.dart';

/// 选一个歌词文件，返回文件名与文本。正式版走系统选择器，样例给出各格式文件。
typedef LyricsPicker =
    Future<({String name, String text})?> Function(BuildContext context);

/// 内嵌歌词：卡片里直接按识别出的格式试播，状态行显示格式、行数、逐字和双语。
/// 底部一排操作：编辑（全屏原文编辑）、粘贴（用剪贴板替换）、导入歌词文件。
class TagLyricsField extends StatefulWidget {
  const TagLyricsField({
    super.key,
    required this.draft,
    required this.accent,
    required this.hue,
    required this.duration,
    this.pickLyrics,
  });

  final TagDraft draft;
  final Color accent;
  final double hue;
  final Duration duration;
  final LyricsPicker? pickLyrics;

  @override
  State<TagLyricsField> createState() => _TagLyricsFieldState();
}

class _TagLyricsFieldState extends State<TagLyricsField> {
  /// 最近导入的文件名，帮格式识别看扩展名。
  String? _fileName;
  late String _raw;
  ParsedLyrics _parsed = const ParsedLyrics.empty();
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    widget.draft.addListener(_sync);
    _parse();
  }

  @override
  void didUpdateWidget(TagLyricsField old) {
    super.didUpdateWidget(old);
    if (identical(old.draft, widget.draft)) return;
    // 换了草稿：改听新草稿，识别结果跟着换。
    old.draft.removeListener(_sync);
    widget.draft.addListener(_sync);
    _fileName = null;
    _parse();
  }

  void _sync() {
    if (widget.draft[TagField.lyrics] != _raw) setState(_parse);
  }

  void _parse() {
    _raw = widget.draft[TagField.lyrics];
    if (widget.draft.problem(TagField.lyrics) != null) {
      _parsed = const ParsedLyrics.empty();
      _invalid = false;
      return;
    }
    final r = parseTagLyrics(_raw, fileName: _fileName);
    _parsed = r.parsed;
    _invalid = r.invalid;
  }

  void _set(String text, {String? fileName}) {
    if (widget.draft.saving) return;
    _fileName = fileName;
    widget.draft.set(TagField.lyrics, text);
  }

  Future<void> _edit() async {
    EchoHaptics.selectionClick(context);
    FocusScope.of(context).unfocus();
    final text = await openLyricsEditor(
      context,
      initial: widget.draft[TagField.lyrics],
      accent: widget.accent,
      fileName: _fileName,
    );
    if (text != null && mounted && text != widget.draft[TagField.lyrics]) {
      _set(text);
    }
  }

  Future<void> _paste() async {
    EchoHaptics.selectionClick(context);
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text;
    if (text == null || text.trim().isEmpty) {
      showEchoToast(context, context.l10n.tagClipboardEmpty);
      return;
    }
    _set(text);
  }

  Future<void> _import() async {
    final pick = widget.pickLyrics;
    if (pick == null) return;
    EchoHaptics.selectionClick(context);
    final ({String name, String text})? file;
    try {
      file = await pick(context);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
      return;
    }
    if (file == null || !mounted) return;
    _set(file.text, fileName: file.name);
  }

  @override
  void dispose() {
    widget.draft.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final changed = widget.draft.changed(TagField.lyrics);
    final problem = switch (widget.draft.problem(TagField.lyrics)) {
      TagProblem.lyricsLength => l.tagLyricsTooLong,
      TagProblem.invalidText => l.tagInvalidText,
      _ => null,
    };
    final empty = _raw.trim().isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!empty || changed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: empty || problem != null
                      ? const SizedBox.shrink()
                      : LyricsStatusLine(
                          parsed: _parsed,
                          invalid: _invalid,
                          changedAccent: changed ? widget.accent : null,
                        ),
                ),
                if (changed)
                  _IconAction(
                    icon: Icons.undo_rounded,
                    label: l.tagRevert(l.lyrics),
                    onTap: () {
                      _fileName = null;
                      widget.draft.revert(TagField.lyrics);
                    },
                  )
                else
                  const SizedBox(height: 40),
              ],
            ),
          ),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: problem != null
                ? _Notice(
                    key: ValueKey(problem),
                    icon: Icons.error_outline_rounded,
                    message: problem,
                    action: l.tagLyricsShowSource,
                    onAction: _edit,
                  )
                : empty
                ? _Notice(
                    key: const ValueKey('empty'),
                    icon: Icons.lyrics_outlined,
                    message: l.tagLyricsEmpty,
                  )
                : _invalid || _parsed.isEmpty
                ? _Notice(
                    key: ValueKey(_invalid ? 'invalid' : 'nolines'),
                    icon: Icons.error_outline_rounded,
                    message: _invalid ? l.tagLyricsInvalid : l.tagLyricsNoLines,
                    action: l.tagLyricsShowSource,
                    onAction: _edit,
                  )
                : LyricsPreview(
                    key: ValueKey(_raw.hashCode),
                    lyrics: _parsed,
                    hue: widget.hue,
                    duration: widget.duration,
                  ),
          ),
        ),
        Container(height: .5, color: c.line),
        SizedBox(
          height: 48,
          child: Row(
            children: [
              _BarAction(
                icon: Icons.edit_outlined,
                label: l.tagLyricsEditShort,
                semantics: l.tagLyricsEditTitle,
                onTap: _edit,
              ),
              _BarAction(
                icon: Icons.content_paste_rounded,
                label: l.tagLyricsPaste,
                onTap: _paste,
              ),
              if (widget.pickLyrics != null)
                _BarAction(
                  icon: Icons.file_open_outlined,
                  label: l.tagLyricsImportShort,
                  semantics: l.tagLyricsImport,
                  onTap: _import,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 卡片底部的一格操作：图标加短文字，几格平分宽度。
class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.semantics,
  });
  final IconData icon;
  final String label;
  final String? semantics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Expanded(
      child: Pressable(
        scale: .94,
        semanticLabel: semantics ?? label,
        onTap: onTap,
        child: Center(
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: c.fg2),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: c.fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌词框里的说明：空、无法解析或没有歌词行，附一个动作（导入或查看原文）。
class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.icon,
    required this.message,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      child: Column(
        children: [
          Icon(icon, size: 28, color: c.fg3),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.4, color: c.fg2),
          ),
          if (action case final label?) ...[
            const SizedBox(height: 12),
            Pressable(
              scale: .95,
              semanticLabel: label,
              onTap: () {
                EchoHaptics.selectionClick(context);
                onAction?.call();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: .07),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .86,
    semanticLabel: label,
    onTap: () {
      EchoHaptics.selectionClick(context);
      onTap();
    },
    child: SizedBox.square(
      dimension: 40,
      child: Icon(icon, size: 20, color: EchoColors.of(context).fg2),
    ),
  );
}
