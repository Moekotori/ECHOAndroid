import 'package:flutter/foundation.dart' show mergeSort;

import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';
import 'segmented_caption.dart';

/// TTML（Apple Music、AMLL 等）：`<p begin end>` 是一行，内层带 `begin` 的 `<span>` 是逐字；
/// `ttm:role="x-translation"`/`"x-roman"` 的 span 是翻译和罗马音，`x-bg` 是和声。
///
/// 移植自 ECHOAndroid `EchoTtmlParser`（AGPL-3.0）。原版用 DOM 解析；这里自带一个只认
/// 元素、属性、文本和 CDATA 的小读取器，拒绝 DOCTYPE 与实体声明。
abstract final class TtmlParser {
  static final _rootTag = RegExp(
    r'<(?:[\w.-]+:)?tt(?:\s|>)',
    caseSensitive: false,
  );

  static bool looksLike(String t) =>
      _rootTag.hasMatch(t) ||
      t.contains('<timedtext') ||
      t.contains('<transcript') ||
      (t.contains('<p ') && t.contains('begin='));

  static ParsedLyrics parse(String text) {
    if (text.contains('<!DOCTYPE') || text.contains('<!ENTITY')) {
      throw const LyricsFormatException(
        LyricsFormat.ttml,
        'DOCTYPE and entity declarations are not supported',
      );
    }
    final root = _XmlReader(text).read();
    final tag = root.children.whereType<_Element>().firstOrNull?.tag;
    if (tag == 'timedtext' || tag == 'transcript') {
      final transcript = tag == 'transcript';
      final lines = <LyricLine>[];
      for (final row
          in root
              .descendants()
              .where((e) => e.tag == (transcript ? 'text' : 'p'))
              .take(10000)) {
        int? seconds(String key) {
          final s = double.tryParse(row.attr(key));
          return s != null && s.isFinite && s.abs() <= 360000
              ? (s * 1000).round()
              : null;
        }

        final start = transcript
            ? seconds('start')
            : int.tryParse(row.attr('t'));
        final duration = transcript
            ? seconds('dur')
            : int.tryParse(row.attr('d'));
        if (start == null || row.children.length > 2000) continue;
        final line = segmentedCaption(start, duration, [
          for (final part in row.children)
            if (part is _Text)
              (part.value, null)
            else if (part is _Element)
              (part.annotationText(), int.tryParse(part.attr('t'))),
        ]);
        if (line != null) lines.add(line);
      }
      mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
      return ParsedLyrics(format: LyricsFormat.srv, lines: lines);
    }
    final metadata = <String, String>{};
    for (final meta in root.descendants().where((e) => e.tag == 'meta')) {
      final key = meta.attr('key');
      if (key.isNotEmpty) metadata[key] = meta.attr('value');
    }
    final extras = _annotations(root);
    Iterable<LyricAlternate> annotationsFor(_Element element) sync* {
      for (final key in {element.attr('key'), element.attr('id')}) {
        if (key.isNotEmpty) yield* extras[key] ?? const [];
      }
    }

    final lines = <LyricLine>[];
    for (final p in root.descendants().where((e) => e.tag == 'p')) {
      final begin = _clock(p.attr('begin')) ?? _firstSungStart(p);
      final finish = _end(p, begin);
      final line = _line(
        p,
        start: begin,
        end: finish,
        background: p.roles.contains('x-bg'),
        extras: annotationsFor(p),
      );
      if (line != null) lines.add(line);
      for (final voice in _backingVoices(p)) {
        final start =
            _clock(voice.attr('begin')) ?? _firstSungStart(voice) ?? begin;
        final background = _line(
          voice,
          start: start,
          end: _end(voice, start),
          background: true,
          inheritedSpeaker: p.attr('agent'),
          parentEnd: finish,
          extras: annotationsFor(voice),
        );
        if (background != null) lines.add(background);
      }
    }
    // 纯文本 TTML 仍然可读，混合文件里的无轴行不能抢占播放时钟。
    final synced = lines.any((line) => !line.at.isNegative);
    if (synced) {
      final notes = <String>[];
      LyricLine wrap(LyricLine line, bool prefix) {
        if (notes.isEmpty) return line;
        final value = notes.join('\n');
        notes.clear();
        final text = prefix ? '$value\n' : '\n$value';
        final time = prefix
            ? line.at
            : line.end ??
                  line.words.lastOrNull?.end ??
                  line.words.lastOrNull?.start ??
                  line.at;
        final marker = LyricWord(time, text, end: time);
        return LyricLine(
          line.at,
          prefix ? text + line.text : line.text + text,
          end: line.end,
          translation: line.translation,
          romanization: line.romanization,
          alternates: line.alternates,
          speaker: line.speaker,
          background: line.background,
          words: !line.hasWords
              ? const []
              : prefix
              ? [marker, ...line.words]
              : [...line.words, marker],
        );
      }

      var count = 0;
      for (final line in lines) {
        if (line.at.isNegative) {
          notes.add(line.text);
        } else {
          lines[count++] = wrap(line, true);
        }
      }
      lines.length = count;
      if (notes.isNotEmpty) lines.last = wrap(lines.last, false);
      mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
    }
    return ParsedLyrics(
      format: !synced && lines.isNotEmpty
          ? LyricsFormat.plain
          : LyricsFormat.ttml,
      lines: lines,
      metadata: metadata,
    );
  }

  // 文件头的标识、语言和类型有时标在 text 上，有时标在外层轨道上。
  static Map<String, List<LyricAlternate>> _annotations(_Element root) {
    final extras = <String, List<LyricAlternate>>{};
    void collect(_Element e, String role, String target, String language) {
      final kind = [
        e.tag,
        e.attr('role'),
        e.attr('type'),
      ].join(' ').toLowerCase();
      if (kind.contains('roman') || kind.contains('transliteration')) {
        role = 'romanization';
      } else if (kind.contains('translation') || kind.contains('subtitle')) {
        role = 'translation';
      }
      for (final name in const ['for', 'target', 'key']) {
        final value = e.attr(name).trim();
        if (value.isNotEmpty) {
          target = value.startsWith('#') ? value.substring(1) : value;
          break;
        }
      }
      if (e.attr('lang').isNotEmpty) language = e.attr('lang');
      final direct =
          e.attr('for').isNotEmpty &&
          role.isNotEmpty &&
          !e.children.whereType<_Element>().any((child) => child.tag == 'text');
      if (target.isNotEmpty && (e.tag == 'text' || direct)) {
        final value = e.annotationText();
        if (value.isNotEmpty) {
          (extras[target] ??= []).add(
            LyricAlternate(
              role.isEmpty ? 'translation' : role,
              value,
              language: language.isEmpty ? null : language,
            ),
          );
        }
        return;
      }
      for (final child in e.children.whereType<_Element>()) {
        collect(child, role, target, language);
      }
    }

    for (final head in root.descendants().where((e) => e.tag == 'head')) {
      collect(head, '', '', '');
    }
    return extras;
  }

  static Iterable<_Element> _backingVoices(_Element parent) sync* {
    for (final child in parent.children.whereType<_Element>()) {
      if (child.roles.contains('x-bg')) yield child;
      if (!child.roles.any(_annotationsOnly.contains)) {
        yield* _backingVoices(child);
      }
    }
  }

  // 无行首时只统计当前声部实际唱出的文字，忽略空标签和注释的时间。
  static int? _firstSungStart(_Element parent, [int? inherited]) {
    int? first;
    for (final child in parent.children) {
      int? time;
      if (child is _Element) {
        if (child.roles.contains('x-bg') ||
            child.roles.any(_annotationsOnly.contains)) {
          continue;
        }
        time = _firstSungStart(child, _clock(child.attr('begin')) ?? inherited);
      } else if (child is _Text && child.value.trim().isNotEmpty) {
        time = inherited;
      }
      if (time != null && (first == null || time < first)) first = time;
    }
    return first;
  }

  static const _annotationsOnly = {
    'x-translation',
    'x-roman',
    'x-romanization',
  };

  static LyricLine? _line(
    _Element p, {
    bool background = false,
    String inheritedSpeaker = '',
    required int? start,
    required int? end,
    int? parentEnd,
    required Iterable<LyricAlternate> extras,
  }) {
    final at = start == null ? LyricLine.untimed : ms(start);
    final agent = p.attr('agent');
    final speaker = agent.isNotEmpty
        ? agent
        : inheritedSpeaker.isEmpty
        ? null
        : inheritedSpeaker;
    final words = <_Word>[];
    var timed = false;
    final full = StringBuffer();
    final alternates = <LyricAlternate>[];
    final seen = <(String, String, String?)>{};
    void add(LyricAlternate entry) {
      if (entry.text.isNotEmpty &&
          seen.add((entry.role, entry.text, entry.language))) {
        alternates.add(entry);
      }
    }

    void visit(_Node node, int? ws, int? we) {
      if (node is _Element) {
        final roles = node.roles;
        if (roles.contains('x-bg')) return;
        if (roles.any(_annotationsOnly.contains)) {
          final lang = node.attr('lang');
          add(
            LyricAlternate(
              roles.contains('x-translation') ? 'translation' : 'romanization',
              node.annotationText(),
              language: lang.isEmpty ? null : lang,
            ),
          );
          return;
        }
        if (node.tag == 'br') {
          full.write('\n');
          if (words.isNotEmpty) words.last.text += '\n';
          return;
        }
        final ownStart = _clock(node.attr('begin'));
        final b = ownStart ?? ws;
        final e = _end(node, b ?? start) ?? (ownStart == null ? we : null);
        for (final c in node.children) {
          visit(c, b, e);
        }
      } else if (node is _Text) {
        final raw = node.value;
        // 排版缩进不是唱出来的空格；行内的显式空格保留。
        if (raw.trim().isEmpty && raw.contains('\n')) return;
        final v = raw.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');
        if (v.isEmpty) return;
        full.write(v);
        if (ws != null && v.trim().isNotEmpty) {
          timed = true;
          words.add(_Word(ws, we, v));
        } else if (words.isNotEmpty) {
          words.last.text += v;
        } else {
          words.add(_Word(start ?? 0, null, v));
        }
      }
    }

    for (final c in p.children) {
      visit(c, null, null);
    }
    final text = full.toString().trim();
    if (text.isEmpty) return null;
    extras.forEach(add);
    final translation = alternates
        .where((a) => a.role == 'translation')
        .firstOrNull
        ?.text;
    final romanization = alternates
        .where((a) => a.role == 'romanization')
        .firstOrNull
        ?.text;
    final wordEnd = words.lastOrNull?.end;
    final until = end ?? (background ? wordEnd ?? parentEnd : null);
    final finish = until != null && start != null && until > start
        ? ms(until)
        : null;
    if (!timed || start == null) {
      return LyricLine(
        at,
        text,
        end: finish,
        speaker: speaker,
        background: background,
        alternates: alternates,
        translation: translation,
        romanization: romanization,
      );
    }
    // 首尾空白去掉，保证各词拼起来等于整行文字。
    words.first.text = words.first.text.trimLeft();
    words.last.text = words.last.text.trimRight();
    return LyricLine.timed(
      at,
      [
        for (final w in words)
          if (w.text.isNotEmpty)
            LyricWord(
              ms(w.start),
              w.text,
              end: w.end == null ? null : ms(w.end!),
            ),
      ],
      end: finish,
      speaker: speaker,
      background: background,
      alternates: alternates,
      translation: translation,
      romanization: romanization,
    );
  }

  static int? _end(_Element e, int? start) {
    final end = _clock(e.attr('end'));
    if (end != null && (start == null || end > start)) return end;
    final dur = _clock(e.attr('dur'));
    return start != null && dur != null && dur > 0 ? start + dur : null;
  }

  // 拆开小数部分，避免 1.001 秒经浮点截断变成 1000 毫秒。
  static final _time = RegExp(
    r'^(?:(?:(\d{1,3}):)?(\d{1,3}):)?(\d{1,9})(?:\.(\d+))?s?$',
  );

  static int? _clock(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return null;
    if (v.endsWith('ms')) {
      final n = double.tryParse(v.substring(0, v.length - 2));
      return n == null || !n.isFinite || n < 0 ? null : safeMs(n);
    }
    final m = _time.firstMatch(v.startsWith('.') ? '0$v' : v);
    if (m == null) return null;
    return int.parse(m[1] ?? '0') * 3600000 +
        int.parse(m[2] ?? '0') * 60000 +
        int.parse(m[3]!) * 1000 +
        fractionMs(m[4] ?? '');
  }
}

class _Word {
  _Word(this.start, this.end, this.text);
  final int start;
  final int? end;
  String text;
}

sealed class _Node {}

class _Text extends _Node {
  _Text(this.value);
  final String value;
}

class _Element extends _Node {
  _Element(this.tag, this.attrs);

  /// 去掉命名空间前缀的标签名。
  final String tag;
  final Map<String, String> attrs;
  final children = <_Node>[];

  /// 按去掉前缀的属性名取值，例如 `ttm:role` 用 `role` 取。
  String attr(String name) => attrs[name] ?? '';
  static final _space = RegExp(r'\s+');
  List<String> get roles => attr('role').split(_space);

  Iterable<_Element> descendants() sync* {
    for (final c in children) {
      if (c is _Element) {
        yield c;
        yield* c.descendants();
      }
    }
  }

  String annotationText() {
    final out = StringBuffer();
    void write(_Element e) {
      for (final c in e.children) {
        if (c is _Text) {
          if (c.value.trim().isEmpty && c.value.contains('\n')) continue;
          out.write(c.value.replaceAll(_space, ' '));
        } else if (c is _Element) {
          if (c.tag == 'br') {
            out.writeln();
          } else if (!c.roles.contains('x-bg')) {
            write(c);
          }
        }
      }
    }

    write(this);
    return out.toString().trim();
  }
}

/// 只够读歌词 TTML 的 XML 读取器：元素、属性、文本、CDATA，跳过注释和处理指令。
class _XmlReader {
  _XmlReader(this.s);
  final String s;
  var i = 0;

  static final _attr = RegExp(r'''([\w:.-]+)\s*=\s*("([^"]*)"|'([^']*)')''');

  _Element read() {
    final root = _Element('#root', const {});
    final stack = [root];
    while (i < s.length) {
      final lt = s.indexOf('<', i);
      if (lt < 0) {
        _text(stack.last, s.substring(i));
        break;
      }
      if (lt > i) _text(stack.last, s.substring(i, lt));
      if (s.startsWith('<!--', lt)) {
        i = _after('-->', lt);
      } else if (s.startsWith('<![CDATA[', lt)) {
        final end = s.indexOf(']]>', lt);
        if (end < 0) throw _broken();
        stack.last.children.add(_Text(s.substring(lt + 9, end)));
        i = end + 3;
      } else if (s.startsWith('<?', lt) || s.startsWith('<!', lt)) {
        i = _after('>', lt);
      } else if (s.startsWith('</', lt)) {
        final gt = s.indexOf('>', lt);
        if (gt < 0) throw _broken();
        final name = _local(s.substring(lt + 2, gt).trim());
        // 容忍未闭合的内层元素：一路弹到同名元素。
        final at = stack.lastIndexWhere((e) => e.tag == name);
        if (at > 0) stack.removeRange(at, stack.length);
        i = gt + 1;
      } else {
        final gt = _tagEnd(lt);
        var body = s.substring(lt + 1, gt);
        final selfClosing = body.endsWith('/');
        if (selfClosing) body = body.substring(0, body.length - 1);
        final space = body.indexOf(RegExp(r'\s'));
        final name = _local(space < 0 ? body : body.substring(0, space));
        final attrs = <String, String>{
          if (space >= 0)
            for (final m in _attr.allMatches(body.substring(space)))
              _local(m[1]!): decodeEntities(m[3] ?? m[4] ?? ''),
        };
        final e = _Element(name, attrs);
        stack.last.children.add(e);
        if (!selfClosing) {
          if (stack.length > 64) throw _broken();
          stack.add(e);
        }
        i = gt + 1;
      }
    }
    return root;
  }

  void _text(_Element parent, String raw) {
    if (raw.isNotEmpty) parent.children.add(_Text(decodeEntities(raw)));
  }

  /// 标签结束的 `>`，跳过属性值里的 `>`。
  int _tagEnd(int from) {
    String? quote;
    for (var j = from + 1; j < s.length; j++) {
      final ch = s[j];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '>') {
        return j;
      }
    }
    throw _broken();
  }

  int _after(String token, int from) {
    final end = s.indexOf(token, from);
    if (end < 0) throw _broken();
    return end + token.length;
  }

  static String _local(String name) {
    final c = name.indexOf(':');
    return c < 0 ? name : name.substring(c + 1);
  }

  static LyricsFormatException _broken() =>
      const LyricsFormatException(LyricsFormat.ttml, 'Unterminated XML markup');
}
