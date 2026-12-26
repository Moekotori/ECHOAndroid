import '../lyric_line.dart';
import 'lyrics_markup.dart';

/// JSON3 and SRV share cue-relative offsets. Unstamped fragments continue a word.
LyricLine? segmentedCaption(
  int start,
  int? duration,
  List<(String, int?)> parts,
) {
  if (start < 0 || start > 360000000 || parts.length > 2000) return null;
  final end = duration != null && duration > 0 && duration <= 360000000
      ? start + duration
      : null;
  final groups = <(int, StringBuffer)>[];
  for (final (value, offset) in parts) {
    if (value.isEmpty) continue;
    final time = start + (offset ?? 0).clamp(0, 360000000);
    if (groups.isEmpty ||
        (offset != null &&
            time > groups.last.$1 &&
            (end == null || time < end))) {
      groups.add((time, StringBuffer()));
    }
    groups.last.$2.write(value);
  }
  final body = groups.map((e) => e.$2).join();
  if (body.trim().isEmpty) return null;
  return LyricLine(
    ms(start),
    body,
    end: end == null ? null : ms(end),
    words: [
      if (groups.length > 1)
        for (final (index, (time, text)) in groups.indexed)
          LyricWord(
            ms(time),
            text.toString(),
            end: index + 1 < groups.length
                ? ms(groups[index + 1].$1)
                : end == null
                ? null
                : ms(end),
          ),
    ],
  );
}
