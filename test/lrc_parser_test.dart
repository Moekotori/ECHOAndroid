import 'package:echo_mobile/features/lyrics/formats/lrc_parser.dart';
import 'package:flutter_test/flutter_test.dart';

// 前五个用例的输入与期望照搬 ECHOAndroid 的 EchoLrcParserTest、LyricsRegressionTest
// （third_party/echoandroid 2f3cdfcf），用来对照两端行为。
List<int> starts(LrcDocument d) => [
  for (final l in d.lines) l.at.inMilliseconds,
];

void main() {
  test('纯汉字行只在同文件有明确日文注音顺序时调整', () {
    const title = '[00:01.00]東京\n[00:01.00]toukyou\n[00:01.00]东京';
    expect(LrcParser.parse(title).lines.single.translation, 'toukyou');
    final first = LrcParser.parse(
      '$title\n[00:03.00]青い箱\n[00:03.00]aoi hako\n[00:03.00]蓝盒子',
    ).lines.first;
    expect(first.secondaryCaption('zh'), '东京');
    expect(first.pronunciation, 'toukyou');
  });

  test('同时间的罗马音在译文之前，保留对应逐字时间', () {
    final line = LrcParser.parse(
      '[00:01.00]青い箱\n'
      '[00:01.00]<00:01.00>ao <00:01.25>i <00:01.50>hako\n'
      '[00:01.00]蓝盒子',
    ).lines.single;
    expect(line.secondaryCaption('zh'), '蓝盒子');
    expect(line.pronunciation, 'ao i hako');
    expect(line.romanizationWords.last.start.inMilliseconds, 1500);
  });

  test('一行多个时间标签与同时间的翻译行', () {
    final d = LrcParser.parse(
      '[ti:LiFE Garden]\n[00:01.00][00:02.00]Primary line\n[00:01.00]翻译行',
    );
    expect(d.metadata['ti'], 'LiFE Garden');
    expect(starts(d), [1000, 2000]);
    expect(d.lines[0].text, 'Primary line');
    expect(d.lines[0].translation, '翻译行');
    expect(d.lines[1].translation, isNull);
  });

  test('增强 LRC 逐字时间', () {
    final d = LrcParser.parse('[00:03.50]<00:03.50>LiFE <00:03.90>Garden');
    final line = d.lines.single;
    expect(d.enhanced, isTrue);
    expect(line.text, 'LiFE Garden');
    expect(line.words.length, 2);
    expect(line.words[0].start.inMilliseconds, 3500);
    expect(line.words[0].end!.inMilliseconds, 3900);
    expect(line.words[1].end, isNull);
  });

  test('逐字标记后的空格保留分词，独立的空格也不会吞掉', () {
    final line = LrcParser.parse(
      '[00:01.00]<00:01.00>Hello<00:01.40> world<00:02.00> <00:02.40>again',
    ).lines.single;
    expect(line.text, 'Hello world again');
    expect(line.words.map((word) => word.text), ['Hello', ' world ', 'again']);
  });

  test('offset 正值让歌词提前', () {
    final d = LrcParser.parse('[offset:250]\n[00:01.00]late');
    expect(starts(d), [750]);
    expect(d.offset, const Duration(milliseconds: 250));
  });

  test('offset 写在末尾也生效，只有时间的空行保留为间奏', () {
    final d = LrcParser.parse('[00:01.00]Hello\n[00:02.00]\n[offset:250]');
    expect(starts(d), [750, 1750]);
    expect(d.lines.last.text, isEmpty);
  });

  test('复制的增强行，逐字时间随行平移', () {
    final d = LrcParser.parse('[00:01.00][00:05.00]<00:01.00>A<00:02.00>B');
    expect(
      [for (final w in d.lines[1].words) w.start.inMilliseconds],
      [5000, 6000],
    );
  });

  test('各词拼起来等于整行文字，末尾空白去掉', () {
    final d = LrcParser.parse(
      '﻿[00:01.5]<00:01.5>风<00:01.80>还在 <00:02.100>吹  ',
    );
    final line = d.lines.single;
    expect(line.at.inMilliseconds, 1500);
    expect(line.words.map((w) => w.text).join(), line.text);
    expect(line.text, '风还在 吹');
    expect(
      [for (final w in line.words) w.start.inMilliseconds],
      [1500, 1800, 2100],
    );
  });

  test('第三行同时间文字作为罗马音，乱序行按时间排好，无时间的行忽略', () {
    final d = LrcParser.parse(
      '[00:10.00]二\r\n[00:05.00]一\r\n[00:05.00]one\r\n[00:05.00]ichi\r\n随便一行',
    );
    expect(starts(d), [5000, 10000]);
    expect(d.lines[0].translation, 'one');
    expect(d.lines[0].romanization, 'ichi');
    expect(d.enhanced, isFalse);
  });

  test('负数 offset 推迟，提前到 0 以前的时间夹到 0', () {
    expect(starts(LrcParser.parse('[offset:-500]\n[00:01.00]a')), [1500]);
    expect(
      LrcParser.parse(
        '[offset:300]\n[00:00.10]<00:00.10>a',
      ).lines.single.words.single.start,
      Duration.zero,
    );
  });

  test('只把行首时间标签用于复制，逐字前的正文保留', () {
    final lines = LrcParser.parse(
      '[00:01.00] [00:02.00]Lead <00:01.40>echo [00:45]',
    ).lines;
    expect(lines.map((line) => line.at.inMilliseconds), [1000, 2000]);
    expect(lines.map((line) => line.text), [
      'Lead echo [00:45]',
      'Lead echo [00:45]',
    ]);
    expect(lines.last.words.map((word) => word.start.inMilliseconds), [
      2000,
      2400,
    ]);
  });

  test('按原时间合并译文，同被偏移到曲首的不同句保持独立', () {
    final lines = LrcParser.parse(
      '[offset:1000]\n[00:00.10]A\n[00:00.20]\n[00:00.20]B\n'
      '[00:00.20]Translation\n[00:00.60]C\n[00:01.40]D',
    ).lines;
    expect(lines.map((line) => line.at.inMilliseconds), [0, 0, 0, 400]);
    expect(lines.map((line) => line.text), ['A', 'B', 'C', 'D']);
    expect(lines.map((line) => line.translation), [
      null,
      'Translation',
      null,
      null,
    ]);
  });
}
