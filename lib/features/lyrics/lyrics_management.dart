import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/share_card.dart';
import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../player/player_sheet.dart';
import 'lyric_line.dart';
import 'lyric_calibration.dart';
import 'lyrics_calibration_dialog.dart';
import 'track_lyrics_search.dart';
import '../../design/echo_dialog.dart';

Future<bool> manageTrackLyrics(
  BuildContext context, {
  required String trackId,
  required String title,
  required String artist,
  required List<LyricLine> current,
  required Duration? Function() position,
}) async {
  final library = LocalMusicLibrary.device;
  if (library == null) return false;
  final sheet = _LyricsManagement(
    trackId: trackId,
    title: title,
    artist: artist,
    library: library,
    current: current,
    position: position,
  );
  return await showPlayerSheet<bool>(
        context,
        title: context.l10n.manageTrackLyrics,
        subtitle: title,
        builder: (_) => Material(type: MaterialType.transparency, child: sheet),
      ) ??
      false;
}

class _LyricsManagement extends StatefulWidget {
  const _LyricsManagement({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.library,
    required this.current,
    required this.position,
  });

  final String trackId, title, artist;
  final LocalMusicLibrary library;
  final List<LyricLine> current;
  final Duration? Function() position;

  @override
  State<_LyricsManagement> createState() => _LyricsManagementState();
}

class _LyricsManagementState extends State<_LyricsManagement> {
  static const _files = LocalLibraryFiles();
  LocalLyricsDocument? _selection;
  int? _offset;
  LyricCalibration? _calibration;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _selection = await _files.lyricsSelection(widget.trackId);
      _offset = await const EchoLocalSync().lyricsOffset(widget.trackId);
      _calibration = LyricCalibration.fromMap(
        await _files.lyricsCalibration(widget.trackId),
      );
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<bool> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (await operation() && mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(LocalLyricsDocument document, String title) async {
    final lines = document.preview?.lines
        .where((line) => line.text.trim().isNotEmpty)
        .take(8)
        .toList();
    if (lines == null || lines.isEmpty) throw const FormatException();
    final l = context.l10n;
    if (await showEchoDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      for (final line in lines)
                        Text(
                          [
                            line.text,
                            if (line.translation case final translation?
                                when translation.trim().isNotEmpty)
                              translation,
                          ].join('\n'),
                        ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l.cancel),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(l.save),
                  ),
                ],
              ),
            ) !=
            true ||
        !mounted) {
      return false;
    }
    await _files.saveLyricsSelection(
      widget.trackId,
      document.text,
      document.name,
    );
    return true;
  }

  Future<bool> _import() async {
    final document = await widget.library.chooseLyricsFile();
    if (!mounted || document == null) return false;
    return _confirm(document, document.name);
  }

  Future<bool> _search() async {
    final candidate = await showEchoDialog<LocalLyricsCandidate>(
      context: context,
      builder: (context) => TrackLyricsSearch(
        title: widget.title,
        artist: widget.artist,
        search: (title, artist) => _files.searchTrackLyrics(
          widget.trackId,
          title: title,
          artist: artist,
        ),
      ),
    );
    if (candidate == null || !mounted) return false;
    return _confirm(candidate.lyrics, candidate.title);
  }

  Future<bool> _edit() async {
    final l = context.l10n;
    final original = _selection?.preview;
    final initial = original == null
        ? widget.current
              .map(
                (line) => line.at.isNegative
                    ? line.text
                    : '${_lrcTime(_sourceTime(line).clamp(0, 0x7fffffff))}${line.text}',
              )
              .join('\n')
        : original.lines
              .where((line) => !line.background)
              .map(
                (line) =>
                    '${line.startMs == null ? '' : _lrcTime(line.startMs!)}${line.text}',
              )
              .join('\n');
    final text = await showEchoDialog<String>(
      context: context,
      builder: (_) => _LyricsEditor(
        initial: initial,
        position: () {
          final position = widget.position();
          if (position == null) return null;
          final ms = _originalTime(position.inMilliseconds);
          return Duration(milliseconds: ms < 0 ? 0 : ms);
        },
      ),
    );
    if (text == null || text == initial || text.trim().isEmpty) return false;
    final preview = await widget.library.previewLyrics(
      text,
      fileName: 'Lyrics.lrc',
    );
    if (preview.lines.every((line) => line.text.trim().isEmpty)) {
      throw FormatException(l.noLyricsMatches);
    }
    await _files.saveLyricsSelection(widget.trackId, text, 'Lyrics.lrc');
    return true;
  }

  Future<bool> _share() async {
    final lines = widget.current
        .where((line) => line.text.trim().isNotEmpty)
        .toList();
    final position = widget.position();
    final current = position == null
        ? lines.first
        : lines.lastWhere(
            (line) => !line.at.isNegative && line.at <= position,
            orElse: () => lines.first,
          );
    await shareEchoCard(
      context,
      heading: 'ECHO',
      body: current.text,
      footer: widget.title,
    );
    return false;
  }

  Future<bool> _setOffset(int offset) async {
    await _files.setLyricsOffset(widget.trackId, offset.clamp(-30000, 30000));
    return true;
  }

  int _originalTime(int ms) {
    final adjusted = ms - (_offset ?? 0);
    final calibration = _calibration;
    return calibration != null && calibration.matches(widget.current)
        ? calibration.original(adjusted)
        : adjusted;
  }

  int _sourceTime(LyricLine line) =>
      line.sourceAt?.inMilliseconds ?? _originalTime(line.at.inMilliseconds);

  Future<bool> _calibrate() async {
    final lines = widget.current
        .where(
          (line) =>
              !line.at.isNegative &&
              !line.background &&
              line.text.trim().isNotEmpty,
        )
        .toList();
    if (lines.length < 2) return false;
    final value = await showEchoDialog<LyricCalibration>(
      context: context,
      builder: (_) => LyricsCalibrationDialog(
        lines: lines,
        position: widget.position,
        originalTime: _sourceTime,
        offset: _offset ?? 0,
      ),
    );
    if (value == null || !mounted) return false;
    await _files.setLyricsCalibration(widget.trackId, value.toMap());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final offset = _offset;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BusyBar(busy: _busy),
        ListTile(
          title: Text(l.importTrackLyrics),
          onTap: _busy ? null : () => _run(_import),
        ),
        ListTile(
          title: Text(l.searchTrackLyrics),
          onTap: _busy ? null : () => _run(_search),
        ),
        ListTile(
          title: Text(l.editTrackLyrics),
          onTap: _busy ? null : () => _run(_edit),
        ),
        if (widget.current.any((line) => line.text.trim().isNotEmpty))
          ListTile(
            title: Text(l.shareLyricsCard),
            onTap: _busy ? null : () => _run(_share),
          ),
        if (_selection != null)
          ListTile(
            title: Text(l.restoreAutomaticLyrics),
            onTap: _busy
                ? null
                : () => _run(() async {
                    await _files.clearLyricsSelection(widget.trackId);
                    return true;
                  }),
          ),
        if (offset != null)
          ListTile(
            title: Text(l.trackLyricsOffset),
            subtitle: Text('${offset > 0 ? '+' : ''}$offset ms'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '−100 ms',
                  onPressed: _busy || offset <= -30000
                      ? null
                      : () => _run(() => _setOffset(offset - 100)),
                  icon: const Icon(Icons.remove_rounded),
                ),
                IconButton(
                  tooltip: '+100 ms',
                  onPressed: _busy || offset >= 30000
                      ? null
                      : () => _run(() => _setOffset(offset + 100)),
                  icon: const Icon(Icons.add_rounded),
                ),
                IconButton(
                  tooltip: l.reset,
                  onPressed: _busy || offset == 0
                      ? null
                      : () => _run(() => _setOffset(0)),
                  icon: const Icon(Icons.restart_alt_rounded),
                ),
              ],
            ),
          ),
        if (widget.current
                .where(
                  (line) =>
                      !line.at.isNegative &&
                      !line.background &&
                      line.text.trim().isNotEmpty,
                )
                .take(2)
                .length ==
            2)
          ListTile(
            title: Text(l.lyricsCalibration),
            onTap: _busy ? null : () => _run(_calibrate),
            trailing: _calibration == null
                ? null
                : IconButton(
                    tooltip: l.reset,
                    icon: const Icon(Icons.restart_alt_rounded),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            await _files.setLyricsCalibration(
                              widget.trackId,
                              null,
                            );
                            return true;
                          }),
                  ),
          ),
      ],
    );
  }
}

String _lrcTime(int ms) {
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final fraction = (ms % 1000).toString().padLeft(3, '0');
  return '[$minutes:$seconds.$fraction]';
}

class _LyricsEditor extends StatefulWidget {
  const _LyricsEditor({required this.initial, required this.position});

  final String initial;
  final Duration? Function() position;

  @override
  State<_LyricsEditor> createState() => _LyricsEditorState();
}

class _LyricsEditorState extends State<_LyricsEditor> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _stamp() {
    final position = widget.position();
    if (position == null) return;
    final cursor = _text.selection.baseOffset.clamp(0, _text.text.length);
    final lineStart = cursor == 0
        ? 0
        : _text.text.lastIndexOf('\n', cursor - 1) + 1;
    final line = _text.text.substring(lineStart);
    final timestamp = RegExp(r'^\[\d+:\d+(?:[.:]\d+)?\]').firstMatch(line);
    final stamp = _lrcTime(position.inMilliseconds);
    final value = _text.text.replaceRange(
      lineStart,
      lineStart + (timestamp?.end ?? 0),
      stamp,
    );
    _text.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: lineStart + stamp.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.editTrackLyrics),
      content: TextField(controller: _text, minLines: 4, maxLines: 8),
      actions: [
        TextButton(onPressed: _stamp, child: Text(l.stampTrackLyrics)),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: Text(l.save),
        ),
      ],
    );
  }
}
