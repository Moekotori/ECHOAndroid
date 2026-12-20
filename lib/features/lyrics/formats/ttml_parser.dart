import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// TTML（Apple Music、AMLL 等）：`<p begin end>` 是一行，内层带 `begin` 的 `<span>` 是逐字；
/// `ttm:role="x-translation"`/`"x-roman"` 的 span 是翻译和罗马音，`x-bg` 是和声。
///
/// 移植自 ECHOAndroid `EchoTtmlParser`（AGPL-3.0）。原版用 DOM 解析；这里自带一个只认
/// 元素、属性、文本和 CDATA 的小读取器，拒绝 DOCTYPE 与实体声明。
abstract final class TtmlParser {
  static bool looksLike(String t) {
    final l = t.toLowerCase();
    return l.contains('<tt') || (l.contains('<p ') && l.contains('begin='));
  }

  static ParsedLyrics parse(String text) {
    if (text.contains('<!DOCTYPE') || text.contains('<!ENTITY')) {
      throw const LyricsFormatException(
        LyricsFormat.ttml,
        'DOCTYPE and entity declarations are not supported',
      );
    }
    final root = _XmlReader(text).read();
    final metadata = <String, String>{};
    for (final meta in root.descendants().where((e) => e.tag == 'meta')) {
      final key = meta.attr('key');
      if (key.isNotEmpty) metadata[key] = meta.attr('value');
    }
    // 部分 TTML 将译文和音译放在 head 中，通过 for 引用正文的 key。
    final extras = <String, List<LyricAlternate>>{};
    for (final track in root.descendants()) {
      final role = switch (track.tag) {
        'translation' => 'translation',
        'transliteration' => 'romanization',
        _ => null,
      };
      if (role == null) continue;
      for (final item in track.descendants()) {
        final key = item.attr('for');
        if (key.isEmpty) continue;
        final value = item.text().trim();
        if (value.isEmpty) continue;
        final lang = item.attr('lang').isEmpty
            ? track.attr('lang')
            : item.attr('lang');
        (extras[key] ??= []).add(
          LyricAlternate(role, value, language: lang.isEmpty ? null : lang),
        );
      }
    }
    final lines = <LyricLine>[];
    for (final p in root.descendants().where((e) => e.tag == 'p')) {
      final key = p.attr('key').isEmpty ? p.attr('id') : p.attr('key');
      final line = _line(p, extras: extras[key] ?? const []);
      if (line != null) lines.add(line);
      for (final voice in p.descendants().where(
        (e) => e.roles.contains('x-bg'),
      )) {
        final background = _line(
          voice,
          background: true,
          inheritedSpeaker: p.attr('agent'),
          parentStart: line?.at.inMilliseconds ?? _clock(p.attr('begin')),
          parentEnd: line?.end?.inMilliseconds ?? _clock(p.attr('end')),
        );
        if (background != null) lines.add(background);
      }
    }
    lines.sort((a, b) => a.at.compareTo(b.at));
    return ParsedLyrics(
      format: LyricsFormat.ttml,
      lines: lines,
      metadata: metadata,
    );
  }

  static Iterable<int> _starts(_Element parent) sync* {
    for (final child in parent.children.whereType<_Element>()) {
      if (child.roles.any(_secondary.contains)) continue;
      final start = _clock(child.attr('begin'));
      if (start != null) yield start;
      yield* _starts(child);
    }
  }

  static const _secondary = {
    'x-bg',
    'x-translation',
    'x-roman',
    'x-romanization',
  };

  static LyricLine? _line(
    _Element p, {
    bool background = false,
    String inheritedSpeaker = '',
    int? parentStart,
    int? parentEnd,
    List<LyricAlternate> extras = const [],
  }) {
    final start =
        _clock(p.attr('begin')) ??
        _starts(p).fold<int?>(null, (a, b) => a == null || b < a ? b : a) ??
        parentStart;
    if (start == null) return null;
    final end = _end(p, start);
    final agent = p.attr('agent');
    final speaker = agent.isNotEmpty
        ? agent
        : inheritedSpeaker.isEmpty
        ? null
        : inheritedSpeaker;
    final words = <_Word>[];
    var timed = false;
    final full = StringBuffer();
    String? translation, romanization;
    final alternates = <LyricAlternate>[];

    void visit(_Node node, int? ws, int? we) {
      if (node is _Element) {
        final roles = node.roles;
        if (roles.contains('x-bg')) return;
        if (roles.any(_secondary.contains)) {
          final v = node.text().trim();
          if (v.isNotEmpty) {
            final lang = node.attr('lang');
            alternates.add(
              LyricAlternate(
                roles.contains('x-translation')
                    ? 'translation'
                    : 'romanization',
                v,
                language: lang.isEmpty ? null : lang,
              ),
            );
            if (roles.contains('x-translation')) {
              translation ??= v;
            } else {
              romanization ??= v;
            }
          }
          return;
        }
        if (node.tag == 'br') {
          full.write('\n');
          if (words.isNotEmpty) words.last.text += '\n';
          return;
        }
        final b = _clock(node.attr('begin')) ?? ws;
        final e = _end(node, b ?? start) ?? we;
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
          words.add(_Word(start, null, v));
        }
      }
    }

    for (final c in p.children) {
      visit(c, null, null);
    }
    final text = full.toString().trim();
    if (text.isEmpty) return null;
    for (final extra in extras) {
      if (alternates.any(
        (a) =>
            a.role == extra.role &&
            a.text == extra.text &&
            a.language == extra.language,
      ))
        continue;
      alternates.add(extra);
      if (extra.role == 'translation') {
        translation ??= extra.text;
      } else {
        romanization ??= extra.text;
      }
    }
    if (!timed) {
      final until =
          end ?? (parentEnd != null && parentEnd > start ? parentEnd : null);
      return LyricLine(
        ms(start),
        text,
        end: until == null ? null : ms(until),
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
      ms(start),
      [
        for (final w in words)
          if (w.text.isNotEmpty)
            LyricWord(
              ms(w.start),
              w.text,
              end: w.end == null ? null : ms(w.end!),
            ),
      ],
      end: end == null ? null : ms(end),
      speaker: speaker,
      background: background,
      alternates: alternates,
      translation: translation,
      romanization: romanization,
    );
  }

  static int? _end(_Element e, int start) =>
      _clock(e.attr('end')) ??
      switch (_clock(e.attr('dur'))) {
        final d? => start + d,
        null => null,
      };

  static int? _clock(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return null;
    if (v.endsWith('ms')) {
      final n = double.tryParse(v.substring(0, v.length - 2));
      return n == null ? null : safeMs(n);
    }
    if (v.endsWith('s')) {
      final n = double.tryParse(v.substring(0, v.length - 1));
      return n == null ? null : safeMs(n * 1000);
    }
    final parts = v.split(':').map(double.tryParse).toList();
    if (parts.isEmpty || parts.length > 3 || parts.contains(null)) return null;
    return safeMs(parts.fold<double>(0, (s, n) => s * 60 + n!) * 1000);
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

  String text() =>
      children.map((c) => c is _Text ? c.value : (c as _Element).text()).join();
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
