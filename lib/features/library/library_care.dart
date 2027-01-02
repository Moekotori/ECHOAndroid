import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import '../lyrics/lyric_matches.dart';
import 'library_care_sources.dart';

enum CareIssue {
  cover,
  lyrics,
  plain,
  lines,
  tags,
  duplicate,
  mismatch,
  protected,
  failed,
}

enum CareResult {
  ready,
  review,
  unmatched,
  skipped,
  saved,
  savedNoCover,
  failed,
}

enum CareStep { scan, prepare, save }

class CareTrack {
  CareTrack(this.track, this.revision, this.edited, this.personal, this.issues);
  final LocalMusicTrack track;
  final String revision;
  final bool edited, personal;
  final Set<CareIssue> issues;
  factory CareTrack.from(LocalMusicTrack track, Map<String, Object?> facts) {
    final edited = facts['edited'] == true,
        personal = facts['protected'] == true;
    final count = facts['lines'] as int;
    return CareTrack(track, facts['revision'] as String, edited, personal, {
      if (facts['artwork'] != true && !track.hasArtwork) CareIssue.cover,
      if (missingTag(track.album) ||
          missingTag(track.artist) ||
          track.year == null ||
          track.trackNumber == null ||
          missingTag(track.albumArtist))
        CareIssue.tags,
      if (count == 0)
        CareIssue.lyrics
      else if (facts['timed'] == 0)
        CareIssue.plain
      else if ((facts['words'] as int) < count)
        CareIssue.lines,
      if (edited || personal) CareIssue.protected,
    });
  }
}

class CareChoice {
  const CareChoice({
    this.release,
    this.text,
    this.label = '',
    this.lines = const [],
    this.percent,
    this.aligned = false,
  });
  final CareRelease? release;
  final String? text;
  final String label;
  final List<String> lines;
  final int? percent;
  final bool aligned;
}

class CareReview {
  CareReview(this.row, this.lyrics, this.result, [this.choices = const []]);
  final CareTrack row;
  final bool lyrics;
  String? lyricsRevision;
  CareResult result;
  List<CareChoice> choices;
}

class CareOptions {
  const CareOptions({
    this.tags = false,
    this.cover = false,
    this.online = false,
    this.fill = false,
    this.calibrate = false,
  });
  final bool tags, cover, online, fill, calibrate;
  bool get ai => fill || calibrate;
  bool get enabled => ai || online || tags || cover;
}

class LibraryCare extends ChangeNotifier {
  LibraryCare(
    this.parent,
    this.parentId, {
    LibraryCareSources? sources,
    this.onChanged,
  }) : sources = sources ?? LibraryCareSources();
  final LocalCollectionParent? parent;
  final String? parentId;
  final LibraryCareSources sources;
  final void Function(String)? onChanged;
  static final writes = StreamController<String>.broadcast();
  static const files = LocalLibraryFiles();
  final rows = <CareTrack>[];
  final groups = <List<CareTrack>>[];
  final reviews = <CareReview>[];
  final counts = <CareIssue, int>{};
  int done = 0, total = 0;
  String title = '';
  bool stopped = false,
      failed = false,
      partial = false,
      disposed = false,
      scanned = false,
      changed = false;
  String? _request;
  CareStep? step;
  int _cursor = 0, _previewBytes = 0;
  CareOptions? _options;
  List<CareTrack> _pending = const [];
  Completer<void>? _pause;
  bool get paused => _pause != null;
  bool get hasMore => _cursor < _pending.length;
  bool get running => step != null;
  bool get _active => !disposed && !stopped;

  @override
  void dispose() {
    disposed = true;
    cancel();
    sources.dispose();
    super.dispose();
  }

  void cancel() {
    stopped = true;
    _pause?.complete();
    _pause = null;
    LyricRanking.cancel(_request);
    _notify();
  }

  void pause() {
    if (paused) {
      _pause!.complete();
      _pause = null;
    } else {
      _pause = Completer();
    }
    _notify();
  }

  Future<bool> _next() async {
    if (_pause case final waiting?) await waiting.future;
    return _active;
  }

  final _clock = Stopwatch()..start();
  void _notify({bool throttle = false}) {
    if (disposed || throttle && _clock.elapsedMilliseconds < 80) return;
    _clock.reset();
    notifyListeners();
  }

  Future<void> _run(CareStep task, Future<void> Function() body) async {
    if (running || disposed) return;
    step = task;
    done = 0;
    total = 0;
    title = '';
    stopped = false;
    failed = false;
    _notify();
    try {
      await body();
    } on Exception {
      if (_active) failed = true;
    } finally {
      step = null;
      _request = null;
      _pause?.complete();
      _pause = null;
      _notify();
    }
  }

  Future<void> scan() => _run(CareStep.scan, () async {
    scanned = false;
    changed = false;
    partial = false;
    rows.clear();
    reviews.clear();
    groups.clear();
    counts.clear();
    _pending = [];
    final ids = <String>{};
    for (int page = 1; await _next(); page++) {
      final songs = await const LocalCollections().page(
        LocalCollectionKind.songs,
        page: page,
        parent: parent,
        parentId: parentId,
      );
      if (!_active) return;
      if (page == 1) total = songs.total;
      if (songs.total != total || songs.entries.isEmpty && done < total) {
        partial = true;
        break;
      }
      for (final entry in songs.entries) {
        if (!await _next()) break;
        final track = entry.track;
        done++;
        if (track == null || !ids.add(track.id)) continue;
        title = track.title;
        try {
          final row = CareTrack.from(
            track,
            await files.inspectLibraryTrack(track.id),
          );
          if (!_active) break;
          rows.add(row);
          for (final issue in row.issues) {
            counts[issue] = (counts[issue] ?? 0) + 1;
          }
        } on Exception {
          rows.add(CareTrack(track, '', true, true, {CareIssue.failed}));
          counts[CareIssue.failed] = (counts[CareIssue.failed] ?? 0) + 1;
        }
        _notify(throttle: true);
      }
      if (done >= total) break;
    }
    groups.addAll(duplicates(rows));
    for (final group in groups) {
      for (final row in group) {
        row.issues.add(CareIssue.duplicate);
      }
    }
    counts[CareIssue.duplicate] = groups.length;
    scanned = _active;
  });

  static List<List<CareTrack>> duplicates(Iterable<CareTrack> rows) {
    final byTitle = <(String, String), List<CareTrack>>{};
    for (final row in rows) {
      final t = row.track;
      if (t.duration.inSeconds <= 0 ||
          missingTag(t.artist) ||
          missingTag(t.title) ||
          t.id.contains('#cue:')) {
        continue;
      }
      (byTitle[(catalogKey(t.title), catalogKey(t.artist))] ??= []).add(row);
    }
    final result = <List<CareTrack>>[];
    for (final batch in byTitle.values.where((e) => e.length > 1)) {
      batch.sort((a, b) => a.track.duration.compareTo(b.track.duration));
      var cluster = <CareTrack>[];
      for (final row in batch) {
        if (cluster.isNotEmpty &&
            (row.track.duration - cluster.first.track.duration).inMilliseconds >
                2000) {
          if (cluster.length > 1) result.add(cluster);
          cluster = [];
        }
        cluster.add(row);
      }
      if (cluster.length > 1) result.add(cluster);
    }
    return result;
  }

  Future<void> prepare(CareOptions options, {CareIssue? issue}) {
    if (running) return Future.value();
    _pending = [
      for (final row in rows)
        if (issue == null || row.issues.contains(issue)) row,
    ];
    _cursor = 0;
    _options = options;
    return nextPage();
  }

  // Retain a bounded review window. The next page uses the original scan
  // order even when catalog enrichment changes a track's sort key.
  Future<void> nextPage() => _run(CareStep.prepare, () async {
    final options = _options!;
    reviews.clear();
    _previewBytes = 0;
    total = _pending.length;
    done = _cursor;
    final start = _cursor;
    while (hasMore && await _next()) {
      final row = _pending[_cursor];
      title = row.track.title;
      if (row.revision.isEmpty) {
        reviews.add(CareReview(row, false, CareResult.failed));
      } else {
        if (options.online || options.ai) {
          await _review(row, true, () => _lyrics(row, options));
        }
        if (!_active) break;
        if (options.tags || options.cover) {
          await _review(row, false, () => _metadata(row, options));
        }
      }
      if (!_active) break;
      done = ++_cursor;
      _notify(throttle: true);
      if (_previewBytes >= 8 * 1024 * 1024 || _cursor - start >= 200) break;
    }
  });

  Future<void> _review(
    CareTrack row,
    bool lyrics,
    Future<CareReview?> Function() body,
  ) async {
    try {
      final result = await body();
      if (result == null || !_active) return;
      reviews.add(result);
      for (final item in result.choices) {
        _previewBytes += (item.text?.length ?? 0) * 2;
      }
    } on Exception {
      if (_active) reviews.add(CareReview(row, lyrics, CareResult.failed));
    }
  }

  Future<CareReview?> _metadata(CareTrack row, CareOptions options) async {
    final cover = options.cover && row.issues.contains(CareIssue.cover);
    final tags = options.tags && row.issues.contains(CareIssue.tags);
    if (!cover && !tags) return null;
    if (row.edited) return CareReview(row, false, CareResult.skipped);
    final matches = await sources.search(row.track, cover: cover, tags: tags);
    final unique = matches.where((m) => m.exact).length == 1;
    return CareReview(
      row,
      false,
      matches.isEmpty
          ? CareResult.unmatched
          : unique
          ? CareResult.ready
          : CareResult.review,
      [for (final m in matches) CareChoice(release: m)],
    );
  }

  Future<CareReview?> _lyrics(CareTrack row, CareOptions options) async {
    final t = row.track;
    if (row.personal || t.id.contains('#cue:')) {
      return CareReview(row, true, CareResult.skipped);
    }
    final absent = row.issues.contains(CareIssue.lyrics);
    final incomplete =
        row.issues.contains(CareIssue.lines) ||
        row.issues.contains(CareIssue.plain);
    if (!absent && !options.calibrate && !(options.fill && incomplete)) {
      return null;
    }
    if (absent && !options.online) {
      return CareReview(row, true, CareResult.unmatched);
    }
    final facts = await files.inspectLibraryTrack(t.id, preview: true);
    if (!_active) return null;
    if (facts['revision'] != row.revision || facts['protected'] == true) {
      return CareReview(row, true, CareResult.skipped);
    }
    final preview = facts['preview'] as Map?;
    final source = preview == null ? null : LocalLyricsPreview.fromMap(preview);
    var alternatives = <LocalLyricsCandidate>[];
    final request = 'care-${DateTime.now().microsecondsSinceEpoch}';
    _request = request;
    try {
      LyricRanking? ranking;
      Future<LyricRanking> compare() => LyricRanking.compare(
        t.id,
        request,
        original: source,
        alternatives: alternatives,
        background: true,
        duration: t.duration,
      );
      if (!absent && options.ai) {
        ranking = await compare();
        if (!_active) return null;
        if (ranking.original?.suspect == true &&
            row.issues.add(CareIssue.mismatch)) {
          counts[CareIssue.mismatch] = (counts[CareIssue.mismatch] ?? 0) + 1;
        }
      }
      if (options.online && (absent || ranking?.original?.suspect == true)) {
        alternatives = await files.searchTrackLyrics(t.id, builtInOnly: true);
        if (!_active) return null;
        if (options.ai && alternatives.isNotEmpty) ranking = await compare();
      }
      final choices = <CareChoice>[];
      final best = ranking?.best;
      if (best != null) {
        final aligned = best.aligned(
          calibrate: options.calibrate,
          fill: options.fill,
        );
        if (aligned != null) {
          choices.add(
            CareChoice(
              text: aligned.json,
              lines: aligned.preview,
              label: best.candidate?.source ?? 'NLA v3',
              percent: best.percent,
              aligned: true,
            ),
          );
        }
      }
      final candidates = ranking == null
          ? alternatives.take(6)
          : ranking.matches.map((m) => m.candidate).nonNulls;
      for (final c in candidates) {
        if (c == best?.candidate && choices.isNotEmpty) continue;
        final lines = c.lyrics.preview?.lines;
        if (lines == null || lines.isEmpty) continue;
        final match = ranking?.matches
            .where((m) => m.candidate == c)
            .firstOrNull;
        choices.add(
          CareChoice(
            text: c.lyrics.text,
            label: [
              c.source,
              c.title,
              c.artist,
            ].where((v) => v.isNotEmpty).join(' · '),
            lines: [for (final line in lines.take(4)) line.text],
            percent: match?.percent,
          ),
        );
      }
      final first = choices.firstOrNull;
      final confident =
          first?.aligned == true ||
          best?.candidate != null &&
              choices.isNotEmpty &&
              candidates.firstOrNull == best?.candidate;
      return CareReview(
        row,
        true,
        choices.isEmpty
            ? (ranking?.original?.reliable == true
                  ? CareResult.skipped
                  : CareResult.unmatched)
            : confident
            ? CareResult.ready
            : CareResult.review,
        choices,
      )..lyricsRevision = facts['lyricsRevision'] as String?;
    } finally {
      _request = null;
    }
  }

  Future<void> save(Map<CareReview, CareChoice> selected) =>
      _run(CareStep.save, () async {
        total = selected.length;
        for (final entry in selected.entries) {
          if (!await _next()) break;
          final review = entry.key, row = review.row, choice = entry.value;
          if (review.result == CareResult.saved ||
              review.result == CareResult.savedNoCover ||
              !review.choices.contains(choice)) {
            continue;
          }
          title = row.track.title;
          try {
            final release = choice.release;
            final art = release?.cover == true
                ? await sources.cover(release!.id)
                : null;
            if (!_active) break;
            final patch = <String, Object>{
              if (release != null) ...release.patch,
              'artwork': ?art,
              if (choice.text case final text?) ...{
                'lyrics': text,
                'aligned': choice.aligned,
              },
            };
            if (patch.isEmpty) {
              review.result = CareResult.unmatched;
            } else if (await files.applyLibraryCare(
              row.track.id,
              review.lyricsRevision ?? row.revision,
              patch,
            )) {
              review.result = release?.cover == true && art == null
                  ? CareResult.savedNoCover
                  : CareResult.saved;
              changed = true;
              review.choices = const [];
              onChanged?.call(row.track.id);
            } else {
              review.result = CareResult.skipped;
            }
          } on Exception {
            review.result = CareResult.failed;
          }
          done++;
          _notify(throttle: true);
        }
      });
}
