import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import 'lyric_calibration.dart';
import 'lyric_line.dart';
import '../../design/echo_dialog.dart';

class LyricsCalibrationDialog extends StatefulWidget {
  const LyricsCalibrationDialog({
    super.key,
    required this.lines,
    required this.position,
    required this.originalTime,
    required this.offset,
    this.displayDelta = 0,
  });

  final List<LyricLine> lines;
  final Duration? Function() position;
  final int Function(LyricLine) originalTime;
  final int offset, displayDelta;

  @override
  State<LyricsCalibrationDialog> createState() =>
      _LyricsCalibrationDialogState();
}

class _LyricsCalibrationDialogState extends State<LyricsCalibrationDialog> {
  late final _anchors = [widget.lines.first, widget.lines.last];
  String _displayTime(LyricLine line) {
    final time = line.at.inMilliseconds + widget.displayDelta;
    return _time(time < 0 ? 0 : time);
  }

  late final _times = [
    for (final line in _anchors)
      TextEditingController(text: _displayTime(line)),
  ];

  @override
  void dispose() {
    for (final controller in _times) {
      controller.dispose();
    }
    super.dispose();
  }

  LyricCalibration? get _calibration {
    final first = _parse(_times[0].text), second = _parse(_times[1].text);
    final start = widget.originalTime(_anchors[0]);
    final end = widget.originalTime(_anchors[1]);
    if (first == null ||
        second == null ||
        second <= first ||
        start < 0 ||
        end <= start) {
      return null;
    }
    return LyricCalibration(
      lyricStart: start,
      lyricEnd: end,
      audioStart: first - widget.offset,
      audioEnd: second - widget.offset,
    );
  }

  Future<void> _chooseLine(int point) async {
    final line = await showEchoDialog<LyricLine>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.lyricsCalibrationChooseLine),
        content: SizedBox(
          width: 360,
          height: 330,
          child: ListView.builder(
            itemCount: widget.lines.length,
            itemBuilder: (context, index) {
              final candidate = widget.lines[index];
              return ListTile(
                title: Text(candidate.text),
                subtitle: Text(_time(candidate.at.inMilliseconds)),
                onTap: () => Navigator.pop(context, candidate),
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || line == null) return;
    setState(() {
      _anchors[point] = line;
      _times[point].text = _displayTime(line);
    });
  }

  void _capture(int point) {
    final position = widget.position();
    if (position == null) return;
    setState(() => _times[point].text = _time(position.inMilliseconds));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, calibration = _calibration;
    return AlertDialog(
      title: Text(l.lyricsCalibration),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(l.lyricsCalibrationHelp),
          for (var point = 0; point < _anchors.length; point++) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                point == 0 ? l.lyricsCalibrationStart : l.lyricsCalibrationEnd,
              ),
              subtitle: Text(
                _anchors[point].text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _chooseLine(point),
            ),
            TextField(
              controller: _times[point],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l.lyricsCalibrationAudioTime,
                hintText: '01:23.456',
                suffixIcon: IconButton(
                  tooltip: l.lyricsCalibrationUseCurrent,
                  icon: const Icon(Icons.my_location),
                  onPressed: () => _capture(point),
                ),
              ),
            ),
          ],
          if (calibration != null)
            Text(
              l.lyricsCalibrationScale(
                (calibration.scale * 100).toStringAsFixed(2),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: calibration == null
              ? null
              : () => Navigator.pop(context, calibration),
          child: Text(l.save),
        ),
      ],
    );
  }
}

String _time(int ms) =>
    '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}';

int? _parse(String text) {
  final parts = text.trim().split(':');
  if (parts.length > 3) return null;
  var seconds = 0.0;
  for (var i = 0; i < parts.length; i++) {
    final part = i == parts.length - 1
        ? double.tryParse(parts[i])
        : int.tryParse(parts[i])?.toDouble();
    if (part == null || !part.isFinite || part < 0 || (i > 0 && part >= 60)) {
      return null;
    }
    seconds = seconds * 60 + part;
  }
  return seconds > 604800 ? null : (seconds * 1000).round();
}
