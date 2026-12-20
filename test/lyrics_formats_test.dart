import 'dart:convert';

import 'package:echo_mobile/features/lyrics/formats/lyrics_parser.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/preview/sample_lyrics_formats.dart';
import 'package:flutter_test/flutter_test.dart';

// 样例文字均为自拟，时间与结构对照 ECHOAndroid core/lyrics 的格式用例。
void main() {
  Duration ms(int v) => Duration(milliseconds: v);

  test('LRC 与增强 LRC', () {
    final lrc = LyricsParser.parse(
      '[ti:晚班车]\n[00:01.50]灯亮了\n[00:01.50]The lights are on\n[00:04.00]车开了',
    );
    expect(lrc.format, LyricsFormat.lrc);
    expect(lrc.lines.first.translation, 'The lights are on');
    expect(lrc.metadata['ti'], '晚班车');

    final elrc = LyricsParser.parse(
      '[00:01.00]<00:01.00>灯<00:01.40>亮<00:01.90>了',
    );
    expect(elrc.format, LyricsFormat.enhancedLrc);
    expect(elrc.lines.single.words.map((w) => w.text).join(), '灯亮了');
  });

  test('LRC 和 YRC 还原 JSON 署名，纯署名不显示原始结构', () {
    const credit = '{"t":250,"c":[{"tx":"作曲："},{"tx":"小云"}]}';
    final plain = LyricsParser.parse(credit.replaceFirst('250', '-1'));
    expect(plain.synced, isFalse);
    expect(plain.lines.single.text, '作曲：小云');
    final lrc = LyricsParser.parse('$credit\r[offset:100]\r[00:01.00]月');
    expect(lrc.lines.map((l) => l.at), [ms(150), ms(900)]);
    final song = LyricsParser.parse(
      jsonEncode({
        'yrc': {'lyric': '$credit\n[1000,500](1000,500,0)月'},
        'tlyric': {'lyric': 'Moon'},
      }),
    );
    expect(song.format, LyricsFormat.yrc);
    expect(song.lines.map((l) => l.text), ['作曲：小云', '月']);
    expect(song.lines.map((l) => l.translation), [null, 'Moon']);
    expect(song.lines.last.words.single.start, ms(1000));
    expect(LyricsParser.parse('$credit\n[00:00.25]月').lines.single.text, '月');
  });

  test('YRC 逐字为绝对时间', () {
    final p = LyricsParser.parse(
      '[1000,1500](1000,400,0)灯(1400,500,0)亮(1900,600,0)了',
    );
    expect(p.format, LyricsFormat.yrc);
    final w = p.lines.single.words;
    expect(w.map((x) => x.text).join(), '灯亮了');
    expect(w[1].start, ms(1400));
    expect(w[2].end, ms(2500));
  });

  test('混合 LRC 保留普通文字和 span 逐字起止', () {
    final line = LyricsParser.parse(
      '[00:01.00]Lead <span begin="00:00:01.400" end="1600ms">echo</span>',
    ).lines.single;
    expect(line.text, 'Lead echo');
    expect(line.words.last.start, ms(1400));
    expect(line.words.last.end, ms(1600));
  });

  test('AWLRC 用内层逐字和角色覆盖外层 LRC', () {
    String pack(String text) =>
        base64Url.encode(utf8.encode(text)).replaceAll('=', '');
    final timed = pack('[00:01.000]<0,250>Hi <250,400>there');
    final translated = pack('[00:01.120]你好');
    final romanized = pack('[00:01.000]hai');
    final parsed = LyricsParser.parse(
      '[ti:Example]\n[00:01.00]Fallback\n'
      '[awlrc:awlrc:$timed,tlrc:$translated,rlrc:$romanized]',
      fileName: 'example.lrc',
    );
    final line = parsed.lines.single;
    expect(parsed.format, LyricsFormat.enhancedLrc);
    expect(parsed.metadata['ti'], 'Example');
    expect(line.text, 'Hi there');
    expect(line.words.last.start, ms(1250));
    expect(line.end, ms(1650));
    expect(line.translation, '你好');
    expect(line.romanization, 'hai');
  });

  test('AWLRC 有效普通内层优先，损坏容器退回外层', () {
    final plain = base64.encode(utf8.encode('[00:01.00]内层'));
    final translated = base64.encode(utf8.encode('[00:01.00]Inside'));
    final embedded = LyricsParser.parse(
      '[00:01.00]外层\n[awlrc:awlrc:%,lrc:$plain,tlrc:$translated]',
    ).lines.single;
    expect(embedded.text, '内层');
    expect(embedded.translation, 'Inside');
    expect(
      LyricsParser.parse('[00:01.00]外层[awlrc:awlrc:%]').lines.single.text,
      '外层',
    );
  });

  test('QRC 词在时间之前，相对时间按行首平移', () {
    final abs = LyricsParser.parse(
      '[1000,1500]灯(1000,400)亮(1400,500)了(1900,600)',
    );
    expect(abs.format, LyricsFormat.qrc);
    expect(abs.lines.single.words[1].start, ms(1400));
    final rel = LyricsParser.parse(
      '[5000,1500]灯(0,400)亮(400,500)了(900,600)',
      fileName: 'a.qrc',
    );
    expect(rel.lines.single.words[1].start, ms(5400));
  });

  test('KRC 相对行首，并读出 language 里的翻译', () {
    final lang = base64.encode(
      utf8.encode(
        jsonEncode({
          'content': [
            {
              'type': 1,
              'lyricContent': [
                ['Lights on'],
              ],
            },
          ],
        }),
      ),
    );
    final p = LyricsParser.parse(
      '[language:$lang]\n[2000,1000]<0,300,0>灯<300,300,0>亮<600,400,0>了',
      fileName: 'a.krc',
    );
    expect(p.format, LyricsFormat.krc);
    expect(p.lines.single.words.first.start, ms(2000));
    expect(p.lines.single.translation, 'Lights on');
  });

  test('TTML 按 key 匹配独立译文和逐字音译，行内译文优先', () {
    final lines = LyricsParser.parse('''
<tt xmlns:itunes="urn:itunes"><head><metadata>
<translations><translation xml:lang="en"><text for="L2">Moon</text><text for="L1">Sun</text></translation></translations>
<transliterations><transliteration><text for="L2"><span>tsu</span><span>ki</span></text></transliteration></transliterations>
</metadata></head><body>
<p itunes:key="L1" begin="1s">日<span role="x-translation">太阳</span></p>
<p itunes:key="L2" begin="2s">月</p>
</body></tt>''').lines;
    expect(lines.first.translation, '太阳');
    expect(lines.first.alternates.last.text, 'Sun');
    expect(lines.last.translation, 'Moon');
    expect(lines.last.alternates.first.language, 'en');
    expect(lines.last.romanization, 'tsuki');
  });

  test('TTML 主唱独立推断时间，无时间的和声沿用所在行', () {
    final lines = LyricsParser.parse('''
<tt><body><p end="4s" agent="v1">
<span role="x-bg" begin="1s">早</span>
<span begin="2s">唱</span><span role="x-bg">和</span>
<span role="x-romanization" begin="0s">chang</span>
</p></body></tt>''').lines;
    final lead = lines.singleWhere((l) => !l.background);
    expect(lead.at, ms(2000));
    expect(lead.text, '唱');
    expect(lead.romanization, 'chang');
    expect(lines.first.at, ms(1000));
    final backing = lines.singleWhere((l) => l.text == '和');
    expect(backing.at, lead.at);
    expect(backing.end, ms(4000));
    expect(backing.speaker, 'v1');
  });

  test('TTML 同时匹配 key 和 id，保留和声译文及注音语言', () {
    final lines = LyricsParser.parse('''
<t:tt xmlns:t="urn:ttml" xmlns:itunes="urn:itunes"><t:head><metadata>
  <translations xml:lang="en"><text for="#K2">Moon<br/>rise</text><text for="L1">Sun</text></translations>
  <romanizations><text target="L2"><span>tsu</span><span>ki</span></text></romanizations>
  <translation xml:lang="fr"><text for="#B">Chœur</text></translation>
</metadata></t:head><t:body>
  <t:p xml:id="L1" begin="1.001s">日<span role="x-translation">太阳</span></t:p>
  <t:p itunes:key="K2" xml:id="L2" end="5s" agent="singer">
    <span begin="0s"/><span role="x-romanization" begin="0.1s">つき</span>
    <span begin="2.001s">月</span><span xml:id="B" role="x-bg"><span begin="3s" end="4s">哦</span></span>
    <span role="x-bg">和</span>
  </t:p>
</t:body></t:tt>''').lines;
    expect(lines.map((l) => l.at.inMilliseconds), [1001, 2001, 2001, 3000]);
    expect(lines.map((l) => l.text), ['日', '月', '和', '哦']);
    expect(lines.first.translation, '太阳');
    expect(lines.first.translationFor('en'), 'Sun');
    expect(lines[1].translationFor('en'), 'Moon\nrise');
    expect(lines[1].romanization, 'つき');
    expect(lines[1].alternates.last.text, 'tsuki');
    expect(lines[2].speaker, 'singer');
    expect(lines[2].end, ms(5000));
    expect(lines[3].end, ms(4000));
    expect(lines[3].translation, 'Chœur');
  });

  test('TTML 无轴正文仍可读，和声不截断主唱', () {
    final doc = LyricsParser.parse('''
<tt><body>
  <p><span role="x-bg" begin="1s" end="1.5s">A</span><span begin="2s">B</span>
    <span role="x-bg"><span begin="3s" dur=".5s">C</span></span></p>
  <p begin="5s">D</p>
</body></tt>''');
    final clock = LyricsClock(lines: doc.lines, position: () => ms(3200));
    addTearDown(clock.dispose);
    expect(clock.activeRows.value, {1, 2});
    expect(clock.endOf(1), ms(5000));
    expect(clock.endOf(2), ms(3500));
    expect(clock.activeAt(ms(3500)), {1});
    final plain = LyricsParser.parse(
      '<tt><body><p>无轴</p><p>下句</p></body></tt>',
    );
    expect(plain.synced, isFalse);
    expect(plain.lines.map((l) => l.text), ['无轴', '下句']);
  });

  test('TTML 逐字、翻译，忽略缩进空白', () {
    const ttml = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body><div>
    <p begin="00:01.000" end="00:03.000">
      <span begin="00:01.000" end="00:01.500">灯</span><span begin="00:01.500" end="00:02.000">亮</span><span begin="00:02.000" end="00:03.000">了</span>
      <span ttm:role="x-translation" xml:lang="en">Lights on</span>
      <span ttm:role="x-translation" xml:lang="ja">灯がともる</span>
      <span ttm:role="x-roman">dēng liàng le</span>
      <span ttm:role="x-bg"><span begin="00:02.000" end="00:02.500">(啊)</span></span>
    </p>
    <p begin="00:04.000" end="00:05.000">车&amp;站</p>
  </div></body>
</tt>''';
    final p = LyricsParser.parse(ttml);
    expect(p.format, LyricsFormat.ttml);
    expect(p.lines.first.text, '灯亮了');
    expect(p.lines.first.words, hasLength(3));
    expect(p.lines.first.translation, 'Lights on');
    expect(p.lines.first.translationFor('ja-JP'), '灯がともる');
    expect(p.lines.first.translationFor('de'), 'Lights on');
    expect(p.lines.first.pronunciation, 'dēng liàng le');
    expect(p.lines.first.alternates.map((row) => row.language), [
      'en',
      'ja',
      null,
    ]);
    expect(p.lines.first.end, ms(3000));
    expect(p.lines[1].background, isTrue);
    expect(p.lines[1].words.single.end, ms(2500));
    expect(p.lines.last.text, '车&站');
    expect(
      () => LyricsParser.parse('<!DOCTYPE x><tt></tt>'),
      throwsA(isA<LyricsFormatException>()),
    );
  });

  test('SRT、WebVTT（含卡拉 OK 时间）与 SBV', () {
    final srt = LyricsParser.parse(
      '1\n00:00:01,000 --> 00:00:02,500\n<i>灯亮了</i>\n\n2\n00:00:03,000 --> 00:00:04,000\n车开了',
    );
    expect(srt.format, LyricsFormat.srt);
    expect(srt.lines.map((l) => l.text), ['灯亮了', '车开了']);

    final vtt = LyricsParser.parse(
      'WEBVTT\n\n00:01.000 --> 00:03.000\n灯<00:01.500>亮<00:02.000>了',
    );
    expect(vtt.format, LyricsFormat.vtt);
    expect(vtt.lines.single.words.map((w) => w.text).join(), '灯亮了');

    final sbv = LyricsParser.parse('0:00:01.000,0:00:02.000\n灯亮了');
    expect(sbv.format, LyricsFormat.sbv);
    expect(sbv.lines.single.at, ms(1000));
  });

  test('ASS 的 \\k 卡拉 OK', () {
    const ass = '''
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\k40}灯{\\k50}亮{\\k60}了''';
    final p = LyricsParser.parse(ass);
    expect(p.format, LyricsFormat.ass);
    final w = p.lines.single.words;
    expect(w.map((x) => x.text).join(), '灯亮了');
    expect(w[1].start, ms(1400));
  });

  test('SAMI 第一段语言为正文，其余为翻译', () {
    final p = LyricsParser.parse(
      '<SAMI><BODY><SYNC Start=1000><P Class=ZHCN>灯亮了<P Class=ENUS>Lights on</SAMI>',
    );
    expect(p.format, LyricsFormat.sami);
    expect(p.lines.single.text, '灯亮了');
    expect(p.lines.single.translation, 'Lights on');
  });

  test('JSON 可读取 QRC 外壳、独立伴随轨和下划线时间字段', () {
    final doc = LyricsParser.parse(
      jsonEncode({
        'qrc': '[1000,600]月(1000,600)',
        'translationLyrics': '[00:01]Moon',
        'romanizationLyrics': '[00:01]tsuki',
      }),
    );
    expect(doc.format, LyricsFormat.qrc);
    expect(doc.lines.single.translation, 'Moon');
    expect(doc.lines.single.romanization, 'tsuki');
    final array = LyricsParser.parse(
      '''{"lyrics":[{"start_ms":1100,"end_ms":2000,
      "words":[{"start_ms":1200,"end_ms":1900,"text":"月"}]}]}''',
    );
    expect(array.lines.single.at, ms(1100));
    expect(array.lines.single.words.single.end, ms(1900));
  });

  test('JSON 行列表与接口外壳', () {
    final rows = LyricsParser.parse(
      jsonEncode({
        'lines': [
          {'startMs': 1000, 'text': '灯亮了', 'translation': 'Lights on'},
        ],
      }),
    );
    expect(rows.format, LyricsFormat.json);
    expect(rows.lines.single.translation, 'Lights on');

    final envelope = LyricsParser.parse(
      jsonEncode({
        'lrc': {'lyric': '[00:01.00]灯亮了'},
        'tlyric': {'lyric': '[00:01.10]Lights on'},
      }),
    );
    expect(envelope.format, LyricsFormat.lrc);
    expect(envelope.lines.single.translation, 'Lights on');
  });

  test('PC 导出 JSON 的分词可省略显示文字里的空格', () {
    final parsed = LyricsParser.parse(
      '{"schema":"echo.lyrics","version":1,"lines":[{"timeMs":1000,'
      '"text":"Hold on","words":[{"startMs":1000,"endMs":1250,"text":"Hold"},'
      '{"startMs":1300,"endMs":1800,"text":"on"}]}]}',
      fileName: 'song.echo-lyrics.json',
    );
    expect(parsed.lines.single.text, 'Hold on');
    expect(parsed.lines.single.words.map((word) => word.text), ['Hold ', 'on']);
    expect(parsed.lines.single.words.last.start, ms(1300));
  });

  test('JSON 的空逐字轨和坏辅助轨不挡住有效的 LRC', () {
    final parsed = LyricsParser.parse(
      jsonEncode({
        'yrc': {'lyric': '[0,500](0,500,0)'},
        'lrc': {'lyric': '[00:01.00]A\n[00:01.20]B'},
        'ytlrc': {'lyric': '{"lrc": "unsupported"}'},
        'tlyric': {'lyric': '[00:01.20]译文'},
      }),
    );
    expect(parsed.format, LyricsFormat.lrc);
    expect(parsed.lines.map((line) => line.text), ['A', 'B']);
    expect(parsed.lines.map((line) => line.translation), [null, '译文']);
  });

  test('JSON 偏移只应用一次，声部、假名和多语译文跟随原行', () {
    final doc = LyricsParser.parse('''{"offsetMs":-100,"lines":[
      {"timeMs":1000,"text":"月","kana":"つき","agentId":"v1","agentName":"Singer",
       "alternateTexts":[{"role":"translation","text":"Moon","language":"en"}],
       "words":[{"startMs":1000,"endMs":2200,"text":"月"}],
       "backgroundVocals":[{"text":"和"},{"text":"哦","timeMs":1300,"endMs":1800}]},
      {"timeMs":3000,"text":"夜"}
    ]}''');
    final lines = doc.lines;
    expect(lines.map((l) => l.at.inMilliseconds), [900, 900, 1200, 2900]);
    expect(lines.first.words.single.end, ms(2100));
    expect(lines.first.pronunciation, 'つき');
    expect(lines.first.translationFor('en'), 'Moon');
    expect(lines[1].speaker, 'v1');
    expect(lines[2].end, ms(1700));
    final pasted = LyricsParser.parse('[ {"timeMs":1200,"text":"A"} ]');
    expect(pasted.lines.single.at, ms(1200));
    final saved = LyricsParser.parse(
      '''{"offset":75,"lines":[
      {"start":1000,"text":"A","alternates":[{"role":"translation","text":"甲"}]}]}''',
    );
    expect(saved.lines.single.at, ms(1000));
    expect(saved.lines.single.translationFor(''), '甲');
  });

  test('JSON 保留无时间轴的正文和嵌套的和声', () {
    final plain = LyricsParser.parse(
      '{"lines":[{"words":"One"},{"text":"Two"}]}',
    );
    expect(plain.synced, isFalse);
    expect(plain.lines.map((line) => line.text), ['One', 'Two']);
    expect(plain.lines.every((line) => line.at.isNegative), isTrue);
    final timed = LyricsParser.parse(
      jsonEncode({
        'lines': [
          {
            'startMs': 1000,
            'text': 'Lead',
            'backgroundVocals': [
              {'startMs': 1200, 'endMs': 2700, 'text': 'Harmony'},
            ],
          },
        ],
      }),
    );
    expect(timed.lines.last.background, isTrue);
    expect(timed.lines.last.end!.inMilliseconds, 2700);
  });

  test('纯文本与空内容', () {
    final p = LyricsParser.parse('灯亮了\n\n车开了');
    expect(p.format, LyricsFormat.plain);
    expect(p.synced, isFalse);
    expect(p.lines, hasLength(2));
    expect(p.lines.every((line) => line.at.isNegative), isTrue);
    final untimedLrc = LyricsParser.parse(
      '[ti:晚班车]\r灯亮了\r车开了',
      fileName: 'song.lrc',
    );
    expect(untimedLrc.metadata['ti'], '晚班车');
    expect(untimedLrc.lines.map((line) => line.text), ['灯亮了', '车开了']);
    expect(untimedLrc.synced, isFalse);
    expect(
      LyricsParser.parsePlain('[00:45] Literal').lines.single.text,
      '[00:45] Literal',
    );
    expect(LyricsParser.parse('  ').isEmpty, isTrue);
    final tagsOnly = LyricsParser.parse('[ti:晚班车]\n[ar:样例]');
    expect(tagsOnly.isEmpty, isTrue);
    expect(tagsOnly.metadata['ti'], '晚班车');
  });

  test('LRCX 逐字按可见字符索引，附件保留语言且跟随原时间', () {
    final parsed = LyricsParser.parse(
      '[offset:1200]\n[00:00.90]Another line\n[00:01.00]🎵好\n'
      '[00:01.00][tt]<0,0><500,1><900,2>\n'
      '[00:01.00][tr:en]Good\n[00:01.00][fu]<こう,1,2>',
    );
    expect(parsed.format, LyricsFormat.lrcx);
    expect(parsed.lines.first.hasWords, isFalse);
    final line = parsed.lines.last;
    expect(line.text, '🎵好');
    expect(line.words.map((word) => word.text), ['🎵', '好']);
    expect(line.words.map((word) => word.start.inMilliseconds), [0, 300]);
    expect(line.words.last.end!.inMilliseconds, 700);
    expect(line.translation, 'Good');
    expect(line.alternates.first.language, 'en');
    expect(line.romanization, '🎵こう');
  });

  test('TRC 累积逐字时长，SNC 读取续行', () {
    final trc = LyricsParser.parse(
      '[offset:250]\n[00:01.25]<500>Hello <1000>world',
    );
    expect(trc.format, LyricsFormat.trc);
    expect(trc.lines.single.text, 'Hello world');
    expect(trc.lines.single.words.map((word) => word.start.inMilliseconds), [
      1000,
      1500,
    ]);
    expect(trc.lines.single.end!.inMilliseconds, 2500);
    final snc = LyricsParser.parse('⑩00000125⑿Hello\nworld\n⑩00006000⑿Bad');
    expect(snc.format, LyricsFormat.snc);
    expect(snc.lines.single.text, 'Hello world');
    expect(snc.lines.single.at.inMilliseconds, 1250);
  });

  test('SPL 保留方括号逐字、正向延后、行尾和多行译文', () {
    final spl = LyricsParser.parse(
      '[offset:100]\n[00:01.00]<00:01.50>你[00:02.00]好[00:03.00]\n'
      '[00:01.00]Hello\nBonjour\n[00:04.00]Next\n[00:05.00]\n[00:05.00]Final',
      fileName: 'song.spl',
    );
    expect(spl.format, LyricsFormat.spl);
    expect(spl.lines.map((line) => line.at.inMilliseconds), [1100, 4100, 5100]);
    expect(spl.lines.first.text, '你好');
    expect(spl.lines.first.words.map((word) => word.start.inMilliseconds), [
      1600,
      2100,
    ]);
    expect(spl.lines.first.translation, 'Hello\nBonjour');
    expect(spl.lines.first.end!.inMilliseconds, 3100);
    expect(spl.lines[1].end!.inMilliseconds, 5100);
  });

  test('粘贴或读回内嵌 SPL 时，根据行内方括号识别逐字', () {
    const raw = '[00:01.0001]灯[00:01.4019]亮[00:02.0001]\nThe light is on';
    for (final fileName in [null, 'song.lrc']) {
      final parsed = LyricsParser.parse(raw, fileName: fileName);
      expect(parsed.format, LyricsFormat.spl);
      expect(parsed.lines.single.text, '灯亮');
      expect(parsed.lines.single.translation, 'The light is on');
      expect(parsed.lines.single.words.last.start, ms(1401));
    }
    final lrc = LyricsParser.parse('[00:01.00][00:03.00]灯亮');
    expect(lrc.format, LyricsFormat.lrc);
    expect(lrc.lines, hasLength(2));
  });

  test('句中方括号保留英语空格、逐字时间、句尾和同时间翻译', () {
    final parsed = LyricsParser.parse(
      '[00:05.700]know [00:05.957]that [00:06.155]I [00:06.273]have[00:07.671]\n'
      '[00:05.700]译文',
      fileName: 'song.lrc',
    );
    final line = parsed.lines.single;
    expect(line.text, 'know that I have');
    expect(line.translation, '译文');
    expect(line.words.map((word) => word.start), [
      ms(5700),
      ms(5957),
      ms(6155),
      ms(6273),
    ]);
    expect(line.end, ms(7671));
  });

  test('普通增强 LRC 保留正文中的方括号和间隔开的行首时间', () {
    final parsed = LyricsParser.parse(
      '[00:01.00] [00:03.00]<00:01.00>Check [00:45]',
    );
    expect(parsed.format, LyricsFormat.enhancedLrc);
    expect(parsed.lines.map((line) => line.at), [ms(1000), ms(3000)]);
    expect(parsed.lines.map((line) => line.text), [
      'Check [00:45]',
      'Check [00:45]',
    ]);
  });

  test('样例各格式文件都能解析出 8 行', () {
    const expected = {
      'lrc': LyricsFormat.lrc,
      'elrc': LyricsFormat.enhancedLrc,
      'yrc': LyricsFormat.yrc,
      'qrc': LyricsFormat.qrc,
      'krc': LyricsFormat.krc,
      'ttml': LyricsFormat.ttml,
      'srt': LyricsFormat.srt,
      'vtt': LyricsFormat.vtt,
      'ass': LyricsFormat.ass,
      'smi': LyricsFormat.sami,
      'json': LyricsFormat.json,
      'txt': LyricsFormat.plain,
    };
    for (final MapEntry(key: name, value: text) in sampleLyricsFiles.entries) {
      final ext = name.split('.').last;
      // 不给文件名，只靠内容识别。
      final p = LyricsParser.parse(text);
      expect(p.format, expected[ext], reason: name);
      expect(p.lines, hasLength(8), reason: name);
      expect(p.lines.first.text, '站牌下的灯一盏盏亮起', reason: name);
      if (p.format.wordTimed || ext == 'ttml' || ext == 'vtt' || ext == 'ass') {
        expect(p.hasWords, isTrue, reason: name);
      }
    }
  });
}
