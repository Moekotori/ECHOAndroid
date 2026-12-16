import 'package:material_ui/material_ui.dart';

import '../features/library/track.dart';
import '../features/tag_editor/tag_editor_host.dart';
import '../features/tag_editor/tag_editor_page.dart';
import '../features/tag_editor/tag_draft.dart';
import '../design/choice_sheet.dart';
import '../l10n/localization.dart';
import 'sample_lyrics.dart';
import 'sample_lyrics_formats.dart';

/// 样例模式的标签编辑：曲目自带的字段之外，补上专辑艺人、编号、流派和自拟 LRC 歌词。
TagValues sampleTagValues(Track t) => TagValues.fromTrack(t).withAll({
  TagField.albumArtist: t.artist,
  TagField.trackNumber: '3',
  TagField.discNumber: '1',
  TagField.composer: t.artist,
  TagField.genre: '民谣',
  TagField.lyrics: _sampleLrc,
});

const sampleGenres = ['流行', '民谣', '摇滚', '独立', '电子', '爵士', '古典', '原声'];

/// 样例保存：停一下让保存中的状态看得见，然后当作已写入。
Future<bool> sampleSaveTags(TagDraft _) async {
  await Future<void>.delayed(const Duration(milliseconds: 650));
  return true;
}

final _sampleLrc = [
  for (final line in sampleLyrics) '[${_stamp(line.at)}]${line.text}',
].join('\n');

String _stamp(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final cs = d.inMilliseconds % 1000 ~/ 10;
  return '${two(d.inMinutes)}:${two(d.inSeconds % 60)}.${two(cs)}';
}

/// 样例入口：首帧后在外壳之上打开标签编辑页，取消后回到正常界面。
class SampleTagEditorStart extends StatefulWidget {
  const SampleTagEditorStart({
    super.key,
    required this.track,
    required this.child,
  });
  final Track track;
  final Widget child;

  @override
  State<SampleTagEditorStart> createState() => _SampleTagEditorStartState();
}

class _SampleTagEditorStartState extends State<SampleTagEditorStart> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      openTagEditor(
        context,
        track: widget.track,
        values: sampleTagValues(widget.track),
        target: TagEditorHost.targetFor(widget.track),
        onSave: sampleSaveTags,
        genres: sampleGenres,
        pickLyrics: pickSampleLyricsFile,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 样例的「导入歌词文件」：从同一段自拟歌词的各格式文件里选一个。
Future<({String name, String text})?> pickSampleLyricsFile(
  BuildContext context,
) async {
  final names = sampleLyricsFiles.keys.toList();
  final name = await showChoiceSheet(
    context,
    title: context.l10n.tagLyricsImport,
    options: [for (final n in names) (n, null)],
    selected: '',
  );
  if (name == null) return null;
  return (name: name, text: sampleLyricsFiles[name]!);
}
