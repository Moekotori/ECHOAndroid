import 'package:material_ui/material_ui.dart';

import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/input_sheet.dart';
import '../../design/sheet_frame.dart';
import '../../design/pressable.dart';
import '../../design/text_sheet.dart';
import '../../l10n/localization.dart';
import 'tag_draft.dart';
import 'tag_fields.dart';

const _standardFields = [
  'TRACKTOTAL',
  'DISCTOTAL',
  'RELEASEDATE',
  'BPM',
  'ISRC',
  'COMMENT',
  'LYRICIST',
  'PUBLISHER',
  'TITLESORT',
  'ARTISTSORT',
  'ALBUMSORT',
];
final _extraName = RegExp(r'^[A-Z0-9][A-Z0-9_. -]{0,63}$');
// 选单里「自定义」一项的键；真实标签名不会以 NUL 开头。
const _custom = '\u0000custom';

/// 高级标签：只列出文件里已有或这次改过的字段，末尾一行添加新字段。
/// 和上面各组同一种卡片与行；值在底部弹层里编辑，每行一个值。
class TagAdvancedFields extends StatelessWidget {
  const TagAdvancedFields({
    super.key,
    required this.draft,
    required this.accent,
  });
  final TagDraft draft;
  final Color accent;

  String label(AppLocalizations l, String key) => switch (key) {
    'TRACKTOTAL' => l.tagTotalTracks,
    'DISCTOTAL' => l.tagTotalDiscs,
    'RELEASEDATE' => l.tagReleaseDate,
    _ => key,
  };

  List<String>? _values(String key, String input) {
    final values = input
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (values.length > 32 ||
        values.any(
          (value) => value.length > 4096 || value.contains('\u0000'),
        )) {
      return null;
    }
    if (values.isEmpty) return values;
    if (key == 'TRACKTOTAL' || key == 'DISCTOTAL') {
      if (values.length != 1) return null;
      final number = int.tryParse(values.single);
      return number != null && number >= 1 && number <= 65535
          ? [number.toString()]
          : null;
    }
    if (key == 'RELEASEDATE') {
      if (values.length != 1) return null;
      final parts = RegExp(
        r'^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?$',
      ).firstMatch(values.single);
      if (parts == null) return null;
      final year = int.parse(parts[1]!);
      final month = int.parse(parts[2] ?? '1');
      final day = int.parse(parts[3] ?? '1');
      final date = DateTime.utc(year, month, day);
      if (year == 0 ||
          date.year != year ||
          date.month != month ||
          date.day != day) {
        return null;
      }
    }
    return values;
  }

  String _valueError(AppLocalizations l, String key) => switch (key) {
    'TRACKTOTAL' || 'DISCTOTAL' => l.tagExtraTotal,
    'RELEASEDATE' => l.tagExtraDate,
    _ => l.tagExtraLength,
  };

  Future<void> _edit(BuildContext context, String key) async {
    final l = context.l10n;
    final initial = draft.extra(key).join('\n');
    final single =
        const {'TRACKTOTAL', 'DISCTOTAL', 'RELEASEDATE'}.contains(key) &&
        !initial.contains('\n');
    final input = await showTextSheet(
      context,
      title: label(l, key),
      initial: initial,
      note: single && initial.isEmpty
          ? _valueError(l, key)
          : l.tagAdvancedValuesHint,
      invalidMessage: _valueError(l, key),
      hint: l.tagEmptyHint,
      maxLength: 32 * 4097,
      maxLines: 6,
      allowEmpty: true,
      accepts: (value) => _values(key, value) != null,
    );
    if (input != null && context.mounted) {
      draft.setExtra(key, _values(key, input)!);
    }
  }

  /// 添加：先从常用字段里挑，最后一项是自定义名称。
  Future<void> _add(BuildContext context, Set<String> shown) async {
    final l = context.l10n;
    final picked = await showChoiceSheet(
      context,
      title: l.tagAdvancedAddField,
      options: [
        for (final key in _standardFields)
          if (!shown.contains(key)) (key, null),
        (_custom, null),
      ],
      selected: '',
      optionLabel: (key) => key == _custom ? l.tagAdvancedAdd : label(l, key),
    );
    if (picked == null || !context.mounted) return;
    if (picked != _custom) return _edit(context, picked);
    // 名称和值同屏填写。校验别名后再交给草稿，避免覆盖列表里的已有字段。
    var name = '', input = '';
    final existing = shown.map(_normalize).toSet();
    final result = await showEchoSheet<(String, List<String>)>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final c = EchoColors.of(context);
          final key = _normalize(name);
          final values = _values(key, input);
          final error = switch (key) {
            '' => null,
            _ when !_extraName.hasMatch(key) => l.tagExtraNameHelp,
            _ when !_editable(key) => l.tagExtraReserved,
            _ when existing.contains(key) => l.tagExtraExists,
            _ when input.contains('\u0000') => l.tagInvalidText,
            _ when values == null => _valueError(l, key),
            _ => null,
          };
          InputDecoration decoration(String hint) => InputDecoration(
            counterText: '',
            hintText: hint,
            hintStyle: TextStyle(color: c.fg3),
            filled: true,
            fillColor: c.fg.withValues(alpha: .06),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          );
          return InputSheet(
            title: l.tagAdvancedAdd,
            submit: l.save,
            error: error,
            onSubmit:
                error != null || key.isEmpty || values == null || values.isEmpty
                ? null
                : () => Navigator.pop(context, (key, values)),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.next,
                  maxLength: 64,
                  decoration: decoration(l.tagAdvancedName),
                  onChanged: (text) => update(() => name = text),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TextField(
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 32 * 4097,
                  decoration: decoration(l.tagExtraContent),
                  onChanged: (text) => update(() => input = text),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (result != null && context.mounted) draft.setExtra(result.$1, result.$2);
  }

  String _normalize(String input) {
    final name = input.trim().toUpperCase();
    return switch (name.replaceAll(RegExp('[^A-Z0-9]'), '')) {
      'TOTALTRACKS' || 'TRACKTOTAL' => 'TRACKTOTAL',
      'TOTALDISCS' || 'DISCTOTAL' => 'DISCTOTAL',
      'RELEASEDATE' || 'ORIGINALDATE' => 'RELEASEDATE',
      'LABEL' || 'ORGANIZATION' || 'PUBLISHER' => 'PUBLISHER',
      _ => name,
    };
  }

  bool _editable(String key) {
    final compact = key.replaceAll(RegExp('[^A-Z0-9]'), '');
    return _extraName.hasMatch(key) &&
        !const {
          'TITLE',
          'ARTIST',
          'ALBUM',
          'ALBUMARTIST',
          'TRACK',
          'TRACKNUMBER',
          'DISC',
          'DISCNUMBER',
          'DATE',
          'YEAR',
          'GENRE',
          'COMPOSER',
          'LYRICS',
          'SYNCEDLYRICS',
          'UNSYNCEDLYRICS',
          'LYRICSTEXT',
          'CUESHEET',
          'METADATABLOCKPICTURE',
          'COVERART',
          'COVERARTMIME',
          'REPLAYGAINTRACKGAIN',
          'REPLAYGAINALBUMGAIN',
          'R128TRACKGAIN',
          'R128ALBUMGAIN',
        }.contains(compact);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) {
        final keys = [
          for (final key in {
            ..._standardFields,
            ...draft.original.extraTags.keys.where(_editable),
            ...draft.extraEdits.keys,
          })
            if (draft.extra(key).isNotEmpty ||
                draft.extraEdits.containsKey(key) ||
                draft.original.extraTags.containsKey(key))
              key,
        ];
        final width = TagLabelScope.measure(context, [
          for (final key in keys) label(l, key),
        ]);
        return TagLabelScope(
          width: width > TagLabelScope.widthOf(context)
              ? width
              : TagLabelScope.widthOf(context),
          child: TagGroup(
            title: l.tagAdvancedTitle,
            children: [
              for (final key in keys)
                TagPickRow(
                  label: label(l, key),
                  value: draft.extra(key).join(' · '),
                  detail: draft.original.extraTagOrigins[key]?.join(' · '),
                  changed: draft.extraEdits.containsKey(key),
                  accent: accent,
                  onTap: () => _edit(context, key),
                  onRevert: () =>
                      draft.setExtra(key, draft.original.extraTags[key] ?? []),
                ),
              Pressable(
                scale: .99,
                semanticLabel: l.tagAdvancedAddField,
                onTap: () => _add(context, keys.toSet()),
                child: SizedBox(
                  height: 50,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Row(
                      children: [
                        Icon(Icons.add_rounded, size: 20, color: accent),
                        const SizedBox(width: 8),
                        Text(
                          l.tagAdvancedAddField,
                          style: TextStyle(fontSize: 15, color: accent),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
