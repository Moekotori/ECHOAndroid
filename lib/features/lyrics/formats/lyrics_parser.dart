import 'dart:convert';

import 'package:flutter/foundation.dart' show mergeSort;

import '../lyric_line.dart';
import 'ass_parser.dart';
import 'additional_lyrics.dart';
import 'awlrc_parser.dart';
import 'json_lyrics_parser.dart';
import 'legacy_timed_lyrics_parser.dart';
import 'line_duration_parser.dart';
import 'lrc_parser.dart';
import 'lrcx_parser.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';
import 'spl_parser.dart';
import 'subtitle_parsers.dart';
import 'ttml_parser.dart';

export 'parsed_lyrics.dart';

/// 歌词格式识别与解析的入口。先看文件扩展名，再按内容特征判断，顺序与旧版
/// `EchoLyricsParser.parse` 一致；都不像时按纯文本逐行处理。
abstract final class LyricsParser {
  static const maxLength = 2 * 1024 * 1024;

  static const fileExtensions = [
    '.lrc', '.elrc', '.lrcx', '.spl', '.trc', '.snc', //
    '.yrc', '.qrc', '.krc', '.ttml', '.dfxp', '.xml',
    '.srt', '.vtt', '.webvtt', '.ass', '.ssa', '.sbv', '.smi', '.sami',
    '.echo-lyrics.json', '.lyrics.json', '.lyrics.xml', '.json',
    '.awlrc',
    '.eslrc',
    '.lrc8',
    '.lrcutf8',
    '.lrc1',
    '.lrc2',
    '.lrcv2',
    '.lrcn',
    '.itt', '.ttml2', '.lys', '.lyl', '.lqe', '.ksc', '.mpl2', '.bcc', '.json3',
    '.srv1', '.srv2', '.srv3', '.ytt', '.lyricsfile.yaml', '.lyricsfile.yml',
    '.lyrics', '.lyric', '.lyr', '.tlrc', '.rlrc', '.txt',
  ];

  static final _lrcTag = RegExp(r'^\[([A-Za-z][\w-]*):(.*)\]$');
  static final _lyricContent = RegExp(
    r'''LyricContent\s*=\s*(["'])(.*?)\1''',
    caseSensitive: false,
    dotAll: true,
  );

  /// 解析 [raw]。[fileName] 只用来看扩展名。格式认出来但内容坏了时抛
  /// [LyricsFormatException]。
  static ParsedLyrics parse(String raw, {String? fileName}) =>
      _tidy(_parse(raw, fileName: fileName));

  /// 手写或损坏的文件里逐字时间可能倒序：词开始不早于上一个词，结束早于开始的丢掉，
  /// 交给下一个词的开始或行尾补。保证扫光只往前走。
  static ParsedLyrics _tidy(ParsedLyrics p) {
    if (!p.hasWords) return p;
    return ParsedLyrics(
      format: p.format,
      metadata: p.metadata,
      lines: [
        for (final l in p.lines)
          if (!l.hasWords)
            l
          else
            LyricLine.timed(
              l.at,
              _monotonic(l.words),
              romanizationWords: _monotonic(l.romanizationWords),
              end: l.end,
              speaker: l.speaker,
              background: l.background,
              alternates: l.alternates,
              translation: l.translation,
              untaggedLrcPair: l.untaggedLrcPair,
              romanization: l.romanization,
            ),
      ],
    );
  }

  static List<LyricWord> _monotonic(List<LyricWord> words) {
    var floor = Duration.zero;
    return [
      for (final w in words)
        () {
          final start = w.start < floor ? floor : w.start;
          floor = start;
          final end = w.end;
          return LyricWord(
            start,
            w.text,
            end: end == null || end < start ? null : end,
          );
        }(),
    ];
  }

  static ParsedLyrics _parse(String raw, {String? fileName}) {
    if (raw.length > maxLength) {
      throw const LyricsFormatException(null, 'Lyrics exceed 2 MB of text');
    }
    final normalized = raw
        .replaceAll('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (normalized.isEmpty) return const ParsedLyrics.empty();

    if (normalized.startsWith('{') && normalized.contains('"tx"')) {
      final rows = const LineSplitter().convert(normalized);
      final credits = rows
          .map((r) => JsonLyricsParser.credit(r.trim()))
          .takeWhile((line) => line != null)
          .nonNulls
          .toList();
      if (credits.isNotEmpty) {
        final rest = rows.skip(credits.length).join('\n').trim();
        final doc = rest.isEmpty
            ? const ParsedLyrics.empty()
            : _body(rest, fileName);
        if (!doc.synced) {
          return ParsedLyrics(
            format: LyricsFormat.plain,
            metadata: doc.metadata,
            lines: [
              for (final line in credits) line.copyWith(at: LyricLine.untimed),
              ...doc.lines,
            ],
          );
        }
        // 仅在前奏内显示署名，和正文同时开始时以正文为准。
        final offset = (int.tryParse(doc.metadata['offset'] ?? '') ?? 0).clamp(
          -600000,
          600000,
        );
        final delta = switch (doc.format) {
          LyricsFormat.lrc ||
          LyricsFormat.enhancedLrc ||
          LyricsFormat.lrcx => -offset,
          LyricsFormat.spl => offset,
          _ => 0,
        };
        final prefix = [
          for (final line in credits)
            if (!line.at.isNegative)
              line.copyWith(at: ms(line.at.inMilliseconds + delta)),
        ]..removeWhere((line) => line.at >= doc.lines.first.at);
        mergeSort(prefix, compare: (a, b) => a.at.compareTo(b.at));
        return ParsedLyrics(
          format: doc.format,
          metadata: doc.metadata,
          lines: [...prefix, ...doc.lines],
        );
      }
    }
    return _body(normalized, fileName);
  }

  static ParsedLyrics _body(String normalized, String? fileName) {
    final name = fileName?.toLowerCase() ?? '';
    bool ext(List<String> e) => e.any(name.endsWith);
    if (AdditionalLyrics.parse(normalized, name) case final result?) {
      return result;
    }
    if (ext(['.json', '.bcc', '.json3']) ||
        JsonLyricsParser.looksLike(normalized)) {
      return JsonLyricsParser.parse(
        normalized,
        nested: (t, n) => _parse(t, fileName: n),
        plain: parsePlain,
      );
    }
    // 部分播放器导出的 XML 把歌词放在 `LyricContent="..."` 属性里。
    final extracted = switch (_lyricContent.firstMatch(normalized)) {
      final m? => decodeEntities(m[2]!),
      null => normalized,
    };
    if (AwlrcParser.parse(extracted) case final awlrc?) return awlrc;
    final text = AwlrcParser.stripContainer(extracted);

    if (ext(['.spl'])) return SplParser.parse(text);
    if (ext(['.lrcx']) || LrcxParser.looksLike(text)) {
      return LrcxParser.parse(text);
    }
    if (ext(['.snc', '.trc']) || LegacyTimedLyricsParser.looksLike(text)) {
      return LegacyTimedLyricsParser.parse(text, snc: ext(['.snc']));
    }
    if (ext(['.smi', '.sami']) || SubtitleParsers.looksLikeSami(text)) {
      return SubtitleParsers.sami(text);
    }
    if (ext(['.sbv']) || SubtitleParsers.looksLikeSbv(text)) {
      return SubtitleParsers.sbv(text);
    }
    if (ext([
          '.ttml',
          '.ttml2',
          '.itt',
          '.dfxp',
          '.srv1',
          '.srv2',
          '.srv3',
          '.ytt',
        ]) ||
        TtmlParser.looksLike(text)) {
      return TtmlParser.parse(text);
    }
    if (ext(['.vtt', '.webvtt']) || SubtitleParsers.looksLikeVtt(text)) {
      return SubtitleParsers.vtt(text);
    }
    if (ext(['.srt']) || SubtitleParsers.looksLikeSrt(text)) {
      return SubtitleParsers.srt(text);
    }
    if (ext(['.ass', '.ssa']) || AssParser.looksLike(text)) {
      return AssParser.parse(text);
    }
    if (ext(['.yrc', '.qrc', '.krc']) || LineDurationParser.looksLike(text)) {
      return LineDurationParser.parse(text, fileName: fileName);
    }
    if (SplParser.looksLike(text)) return SplParser.parse(text);
    if (LrcParser.looksLike(text)) {
      final doc = LrcParser.parse(text);
      return ParsedLyrics(
        format: doc.enhanced ? LyricsFormat.enhancedLrc : LyricsFormat.lrc,
        lines: doc.lines,
        metadata: doc.metadata,
      );
    }
    if (ext(['.xml'])) {
      throw const LyricsFormatException(null, 'Unrecognized XML lyric format');
    }
    return parsePlain(text);
  }

  /// Use the supplied plain-text classification, even when a row resembles LRC.
  static ParsedLyrics parsePlain(String text) {
    if (text.length > maxLength) {
      throw const LyricsFormatException(null, 'Lyrics exceed 2 MB of text');
    }
    final metadata = <String, String>{};
    final lines = <LyricLine>[];
    for (final row
        in text.replaceAll('\uFEFF', '').split(RegExp(r'\r\n?|\n'))) {
      final l = row.trim();
      if (l.isEmpty) continue;
      if (_lrcTag.firstMatch(l) case final m?) {
        metadata[m[1]!.toLowerCase()] = m[2]!.trim();
        continue;
      }
      final value = decodeEntities(stripTags(l));
      if (value.trim().isNotEmpty) {
        lines.add(LyricLine(LyricLine.untimed, value));
      }
    }
    return ParsedLyrics(
      format: LyricsFormat.plain,
      lines: lines,
      metadata: metadata,
    );
  }
}
