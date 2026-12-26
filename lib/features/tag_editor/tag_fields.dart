import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'tag_draft.dart';
import 'tag_genre_sheet.dart';

const _errorInk = Color(0xFFE5484D);
const _labelStyle = TextStyle(fontSize: 14.5);

/// 整页共用的标签列宽：按当前语言里最长的标签量出来，所有输入框左缘对齐，
/// 标签不再被截成省略号。
class TagLabelScope extends InheritedWidget {
  const TagLabelScope({super.key, required this.width, required super.child});
  final double width;

  static double widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TagLabelScope>()?.width ?? 84;

  /// 量出 [labels] 里最宽的一个，加上改动圆点和与输入框之间的空隙。
  static double measure(BuildContext context, Iterable<String> labels) {
    final scaler = MediaQuery.textScalerOf(context);
    // 带上主题字体，量出来的宽度才和实际绘制一致。
    final style = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .merge(_labelStyle);
    var widest = 0.0;
    for (final text in labels) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return (widest + 24).clamp(64.0, 150.0).ceilToDouble();
  }

  @override
  bool updateShouldNotify(TagLabelScope old) => old.width != width;
}

/// 一组字段：组名在卡片外，卡片内各行以发丝线分隔。
class TagGroup extends StatelessWidget {
  const TagGroup({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: c.fg3,
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.isDark ? c.surface : const Color(0xFFFFFFFF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    Container(
                      height: .5,
                      margin: const EdgeInsets.only(left: 16),
                      color: c.line,
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 持有一个字段的输入控制器，并把外部还原同步回输入框。
mixin _FieldBinding<T extends StatefulWidget> on State<T> {
  TagDraft get draft;
  TagField get field;
  late final controller = TextEditingController(text: draft[field]);
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    draft.addListener(_sync);
    focus.addListener(() => setState(() {}));
  }

  void _sync() {
    final v = draft[field];
    if (controller.text != v) {
      controller.value = TextEditingValue(
        text: v,
        selection: TextSelection.collapsed(offset: v.length),
      );
    }
  }

  @override
  void dispose() {
    draft.removeListener(_sync);
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}

String tagLabel(BuildContext context, TagField f) {
  final l = context.l10n;
  return switch (f) {
    TagField.title => l.tagTitle,
    TagField.artist => l.artist,
    TagField.composer => l.composer,
    TagField.album => l.tagAlbum,
    TagField.albumArtist => l.tagAlbumArtist,
    TagField.trackNumber => l.tagTrackNumber,
    TagField.discNumber => l.tagDiscNumber,
    TagField.year => l.year,
    TagField.genre => l.genre,
    TagField.trackGain => l.tagTrackGain,
    TagField.albumGain => l.tagAlbumGain,
    TagField.lyrics => l.lyrics,
  };
}

String? _problemText(BuildContext context, TagProblem? p) => switch (p) {
  null => null,
  TagProblem.required => context.l10n.tagRequired,
  TagProblem.number => context.l10n.tagNumberInvalid,
  TagProblem.year => context.l10n.tagYearInvalid,
  TagProblem.textLength => context.l10n.tagTextTooLong,
  TagProblem.invalidText => context.l10n.tagInvalidText,
  TagProblem.lyricsLength => context.l10n.tagLyricsTooLong,
  TagProblem.replayGain => context.l10n.tagGainInvalid,
};

/// 标签名在左、输入在右的一行。改过的字段标签前出现封面色圆点，右侧出现还原。
class TagTextRow extends StatefulWidget {
  const TagTextRow({
    super.key,
    required this.draft,
    required this.field,
    required this.accent,
    this.hint,
    this.label,
    this.unit,
    this.last = false,
  });

  final TagDraft draft;
  final TagField field;
  final Color accent;

  /// 空值时的占位；不给就显示「未填写」。
  final String? hint;

  /// 行内显示的短标签；不给用字段全名。组名已说明上下文时可以更短。
  final String? label;

  /// 输入框右侧的单位，例如 dB。
  final String? unit;

  /// 组内最后一个输入框，键盘动作改为「完成」。
  final bool last;

  @override
  State<TagTextRow> createState() => _TagTextRowState();
}

class _TagTextRowState extends State<TagTextRow> with _FieldBinding {
  @override
  TagDraft get draft => widget.draft;
  @override
  TagField get field => widget.field;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final f = widget.field;
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) {
        final changed = draft.changed(f);
        // 必填项为空只在离开输入框后才提示，打字过程中不闪红。
        final problem = draft.problem(f);
        final shown = problem == TagProblem.required && focus.hasFocus
            ? null
            : _problemText(context, problem);
        return Padding(
          padding: const EdgeInsets.only(left: 16, right: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: focus.requestFocus,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 50),
                  child: Row(
                    children: [
                      _Label(
                        text: widget.label ?? tagLabel(context, f),
                        changed: changed,
                        accent: widget.accent,
                      ),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          focusNode: focus,
                          onChanged: (v) => draft.set(f, v),
                          keyboardType: f.replayGainKey != null
                              ? const TextInputType.numberWithOptions(
                                  signed: true,
                                  decimal: true,
                                )
                              : f.numeric
                              ? TextInputType.number
                              : TextInputType.text,
                          textInputAction: widget.last
                              ? TextInputAction.done
                              : TextInputAction.next,
                          style: TextStyle(fontSize: 15.5, color: c.fg),
                          cursorColor: widget.accent,
                          cursorWidth: 2,
                          decoration: InputDecoration.collapsed(
                            hintText: widget.hint ?? context.l10n.tagEmptyHint,
                            hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
                          ),
                        ),
                      ),
                      if (widget.unit case final unit?)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            unit,
                            style: TextStyle(fontSize: 14, color: c.fg3),
                          ),
                        ),
                      _Revert(
                        visible: changed,
                        label: context.l10n.tagRevert(tagLabel(context, f)),
                        onTap: () => draft.revert(f),
                      ),
                    ],
                  ),
                ),
              ),
              _Problem(text: shown),
            ],
          ),
        );
      },
    );
  }
}

/// 音轨号与碟片号并排，各占一半。
class TagNumberPair extends StatelessWidget {
  const TagNumberPair({super.key, required this.draft, required this.accent});
  final TagDraft draft;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _NumberCell(
              draft: draft,
              field: TagField.trackNumber,
              accent: accent,
            ),
          ),
          Container(
            width: .5,
            margin: const EdgeInsets.symmetric(vertical: 12),
            color: c.line,
          ),
          Expanded(
            child: _NumberCell(
              draft: draft,
              field: TagField.discNumber,
              accent: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _NumberCell extends StatefulWidget {
  const _NumberCell({
    required this.draft,
    required this.field,
    required this.accent,
  });
  final TagDraft draft;
  final TagField field;
  final Color accent;

  @override
  State<_NumberCell> createState() => _NumberCellState();
}

class _NumberCellState extends State<_NumberCell> with _FieldBinding {
  @override
  TagDraft get draft => widget.draft;
  @override
  TagField get field => widget.field;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: focus.requestFocus,
              child: SizedBox(
                height: 50,
                child: Row(
                  children: [
                    _Label(
                      text: tagLabel(context, field),
                      changed: draft.changed(field),
                      accent: widget.accent,
                    ),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focus,
                        onChanged: (v) => draft.set(field, v),
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        style: TextStyle(
                          fontSize: 15.5,
                          color: c.fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        cursorColor: widget.accent,
                        cursorWidth: 2,
                        decoration: InputDecoration.collapsed(
                          hintText: context.l10n.tagEmptyHint,
                          hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _Problem(text: _problemText(context, draft.problem(field))),
          ],
        ),
      ),
    );
  }
}

/// 流派：一行显示当前值，点开选单里输入新流派或从曲库已有的里挑。
class TagGenreRow extends StatelessWidget {
  const TagGenreRow({
    super.key,
    required this.draft,
    required this.accent,
    required this.genres,
  });
  final TagDraft draft;
  final Color accent;
  final List<String> genres;

  Future<void> _pick(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final picked = await showGenreSheet(
      context,
      current: draft[TagField.genre],
      genres: genres,
    );
    if (picked != null) draft.set(TagField.genre, picked);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => TagPickRow(
        label: tagLabel(context, TagField.genre),
        value: draft[TagField.genre].trim(),
        changed: draft.changed(TagField.genre),
        accent: accent,
        onTap: () => _pick(context),
        onRevert: () => draft.revert(TagField.genre),
      ),
    );
  }
}

/// 点开另行编辑的一行：标签、当前值（空时显示「未填写」）、可选的来源说明，
/// 改过时出现还原，末尾一个箭头。
class TagPickRow extends StatelessWidget {
  const TagPickRow({
    super.key,
    required this.label,
    required this.value,
    required this.changed,
    required this.accent,
    required this.onTap,
    required this.onRevert,
    this.detail,
  });
  final String label, value;
  final String? detail;
  final bool changed;
  final Color accent;
  final VoidCallback onTap, onRevert;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final empty = value.isEmpty;
    return Pressable(
      scale: .99,
      semanticLabel: l.itemSummary(label, empty ? l.tagEmptyHint : value),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Row(
            children: [
              _Label(text: label, changed: changed, accent: accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        empty ? l.tagEmptyHint : value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          color: empty ? c.fg3 : c.fg,
                        ),
                      ),
                      if (detail case final d? when d.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            d,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.fg3),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _Revert(
                visible: changed,
                label: l.tagRevert(label),
                onTap: onRevert,
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: c.fg3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({
    required this.text,
    required this.changed,
    required this.accent,
  });
  final String text;
  final bool changed;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      width: TagLabelScope.widthOf(context),
      child: Row(
        children: [
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _labelStyle.copyWith(color: changed ? c.fg : c.fg2),
            ),
          ),
          AnimatedScale(
            scale: changed ? 1 : 0,
            duration: Motion.of(context, Motion.fast),
            curve: Motion.springOf(context),
            child: Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.only(left: 5),
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
          ),
        ],
      ),
    );
  }
}

class _Revert extends StatelessWidget {
  const _Revert({
    required this.visible,
    required this.label,
    required this.onTap,
  });
  final bool visible;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.fast),
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: a, child: child),
      ),
      child: visible
          ? Pressable(
              key: const ValueKey(true),
              scale: .84,
              semanticLabel: label,
              onTap: () {
                EchoHaptics.selectionClick(context);
                onTap();
              },
              child: SizedBox.square(
                dimension: 40,
                child: Icon(Icons.undo_rounded, size: 18, color: c.fg3),
              ),
            )
          : const SizedBox(key: ValueKey(false), width: 12, height: 40),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text});
  final String? text;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: Motion.of(context, Motion.fast),
    curve: Motion.emphasized,
    alignment: Alignment.topLeft,
    child: text == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: EdgeInsets.only(
              left: TagLabelScope.widthOf(context),
              bottom: 10,
            ),
            child: Text(
              text!,
              style: const TextStyle(fontSize: 12.5, color: _errorInk),
            ),
          ),
  );
}
