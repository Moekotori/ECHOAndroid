import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../library/track.dart';
import 'tag_draft.dart';
import 'tag_lyrics_field.dart';

/// 标签编辑的读写实现，由应用装配处提供；没有时曲目菜单不出现「编辑标签」。
class TagEditorHost extends InheritedWidget {
  const TagEditorHost({
    super.key,
    required this.read,
    required this.save,
    this.genres = const [],
    this.pickCover,
    this.pickLyrics,
    this.isPreview = false,
    required super.child,
  });

  /// 读出一首曲目的完整标签。
  final FutureOr<TagValues?> Function(Track track) read;
  final Future<bool> Function(Track track, TagDraft draft) save;
  final Future<Uint8List?> Function()? pickCover;

  /// 导入歌词文件；为空时编辑页不显示导入。
  final LyricsPicker? pickLyrics;
  final bool isPreview;

  /// 曲库已有的流派，作为快捷选项。
  final List<String> genres;

  static TagEditorHost? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TagEditorHost>();

  /// CUE 分轨和截取片段不改原文件，只更新曲库。
  static TagWriteTarget targetFor(Track t) =>
      t.id.contains('#cue:') ? TagWriteTarget.indexOnly : TagWriteTarget.file;

  @override
  bool updateShouldNotify(TagEditorHost old) =>
      read != old.read ||
      save != old.save ||
      genres != old.genres ||
      pickCover != old.pickCover ||
      isPreview != old.isPreview;
}
