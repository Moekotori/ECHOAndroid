import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../lyrics/formats/lyrics_parser.dart';

/// 识别一段歌词：返回解析结果与是否无法解析。空文本得到空结果。
({ParsedLyrics parsed, bool invalid}) parseTagLyrics(
  String raw, {
  String? fileName,
}) {
  try {
    return (
      parsed: LyricsParser.parse(raw, fileName: fileName),
      invalid: false,
    );
  } catch (_) {
    // 识别出格式但内容坏了（LyricsFormatException），或任何意外错误：
    // 只提示无法解析，原文照常编辑和保存。
    return (parsed: const ParsedLyrics.empty(), invalid: true);
  }
}

/// 全屏编辑歌词原文：顶栏取消、完成；下面是识别状态、粘贴与清空，再下面是整块输入区。
/// 返回新的原文；取消返回 null。
Future<String?> openLyricsEditor(
  BuildContext context, {
  required String initial,
  required Color accent,
  String? fileName,
}) => Navigator.of(context, rootNavigator: true).push<String>(
  PageRouteBuilder(
    fullscreenDialog: true,
    transitionDuration: Motion.of(context, const Duration(milliseconds: 420)),
    reverseTransitionDuration: Motion.of(
      context,
      const Duration(milliseconds: 280),
    ),
    pageBuilder: (context, _, _) => ToastHost(
      bottom: MediaQuery.paddingOf(context).bottom + 24,
      child: _LyricsEditor(
        initial: initial,
        accent: accent,
        fileName: fileName,
      ),
    ),
    transitionsBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
        CurvedAnimation(
          parent: a,
          curve: Motion.emphasized,
          reverseCurve: Motion.exit,
        ),
      ),
      child: child,
    ),
  ),
);

class _LyricsEditor extends StatefulWidget {
  const _LyricsEditor({
    required this.initial,
    required this.accent,
    this.fileName,
  });
  final String initial;
  final Color accent;
  final String? fileName;

  @override
  State<_LyricsEditor> createState() => _LyricsEditorState();
}

class _LyricsEditorState extends State<_LyricsEditor> {
  late final _text = TextEditingController(text: widget.initial);
  final _focus = FocusNode();
  late var _result = parseTagLyrics(widget.initial, fileName: widget.fileName);
  Timer? _debounce;
  bool _confirming = false;

  Future<void> _leave() async {
    if (_confirming) return;
    if (_text.text == widget.initial) {
      Navigator.of(context).pop();
      return;
    }
    _confirming = true;
    _focus.unfocus();
    final l = context.l10n;
    final keep = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.tagDiscardTitle),
        content: Text(l.lyricsDraftDetail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.tagDiscard),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.lyricsKeepDraft),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.tagKeepEditing),
          ),
        ],
      ),
    );
    _confirming = false;
    if (mounted && keep != null) {
      Navigator.of(context).pop(keep ? _text.text : null);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), _reparse);
  }

  void _reparse() {
    if (!mounted) return;
    setState(() => _result = parseTagLyrics(_text.text));
  }

  void _replace(String text) {
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _reparse();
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
    // 有选中就替换选中部分，否则插在光标处；没有光标时整段换掉。
    final sel = _text.selection;
    if (!sel.isValid) {
      _replace(text);
      return;
    }
    final next = _text.text.replaceRange(sel.start, sel.end, text);
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: sel.start + text.length),
    );
    _reparse();
  }

  void _clear() {
    EchoHaptics.selectionClick(context);
    _replace('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final pad = MediaQuery.paddingOf(context);
    final empty = _text.text.trim().isEmpty;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _text,
      builder: (context, value, child) => PopScope<String>(
        canPop: value.text == widget.initial,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(_leave());
        },
        child: child!,
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: Padding(
          padding: EdgeInsets.only(top: pad.top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 52,
                child: Row(
                  children: [
                    _BarText(label: l.cancel, onTap: _leave),
                    Expanded(
                      child: Text(
                        l.tagLyricsEditTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                    ),
                    _BarText(
                      label: l.done,
                      strong: true,
                      onTap: () => Navigator.of(context).pop(_text.text),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: empty
                          ? Text(
                              l.tagLyricsEmpty,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: c.fg3),
                            )
                          : LyricsStatusLine(
                              parsed: _result.parsed,
                              invalid: _result.invalid,
                            ),
                    ),
                    _ToolButton(
                      icon: Icons.content_paste_rounded,
                      label: l.tagLyricsPaste,
                      onTap: _paste,
                    ),
                    if (!empty)
                      _ToolButton(
                        icon: Icons.backspace_outlined,
                        label: l.tagLyricsClear,
                        onTap: _clear,
                      ),
                  ],
                ),
              ),
              Container(height: .5, color: c.line),
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  onChanged: _changed,
                  expands: true,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(LyricsParser.maxLength),
                  ],
                  cursorColor: widget.accent,
                  cursorWidth: 2,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.65,
                    color: c.fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.fromLTRB(
                      20,
                      14,
                      20,
                      pad.bottom + 24,
                    ),
                    hintText: '[00:12.30] …',
                    hintStyle: TextStyle(fontSize: 14, color: c.fg3),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 识别结果：格式徽章、逐字与双语标记、行数；解析失败时一行红字。
class LyricsStatusLine extends StatelessWidget {
  const LyricsStatusLine({
    super.key,
    required this.parsed,
    required this.invalid,
    this.changedAccent,
  });

  final ParsedLyrics parsed;
  final bool invalid;

  /// 歌词改过时在行尾显示的封面色圆点。
  final Color? changedAccent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    if (invalid) {
      return Text(
        l.tagLyricsInvalid,
        style: const TextStyle(fontSize: 12.5, color: Color(0xFFE5484D)),
      );
    }
    Widget tag(String text, {bool strong = false}) => Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: strong ? c.fg : c.fg.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w700,
          letterSpacing: .2,
          color: strong ? c.bg : c.fg2,
        ),
      ),
    );
    return Row(
      children: [
        tag(parsed.format.label, strong: true),
        if (parsed.hasWords) tag(l.tagLyricsWordTimed),
        if (parsed.hasTranslation) tag(l.tagLyricsBilingual),
        Text(
          l.tagLyricsLines(parsed.lines.length),
          style: TextStyle(fontSize: 12, color: c.fg3),
        ),
        if (changedAccent case final accent?)
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(left: 6),
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
      ],
    );
  }
}

class _BarText extends StatelessWidget {
  const _BarText({
    required this.label,
    required this.onTap,
    this.strong = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .9,
      semanticLabel: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
              color: c.fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .9,
      semanticLabel: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: c.fg2),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 13.5, color: c.fg2)),
            ],
          ),
        ),
      ),
    );
  }
}
