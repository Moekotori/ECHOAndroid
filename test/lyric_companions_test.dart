import 'package:echo_mobile/features/connect/pc_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_sidecars.dart';
import 'package:flutter_test/flutter_test.dart';

Duration ms(int value) => Duration(milliseconds: value);

void main() {
  test('乱序、等距、边界及同一时间的重复翻译保持一对一', () {
    final original = [4200, 1000, 2000, 2000, 3000, 5000];
    final translations = [4100, 4300, 1350, 2000, 2000, 3351];
    expect(
      alignLyricCompanion(
        [for (final t in original) LyricLine(ms(t), '正文')],
        [for (final (i, t) in translations.indexed) LyricLine(ms(t), '译$i')],
        350,
      ),
      ['译0', '译2', '译3', '译4', null, null],
    );
  });

  test('署名行紧挨在第一句前，不抢第一句的翻译', () {
    final lines = [
      LyricLine(ms(19800), '曲：竹内まりや'),
      LyricLine(ms(20100), '突然のキスや熱いまなざしで'),
      LyricLine(ms(24000), '恋のプログラムを狂わせないでね'),
    ];
    final attached = attachLyricSidecars(
      lines,
      translation: [
        LyricLine(ms(20000), '可别因为突如其来的亲吻或是火热的眼神'),
        LyricLine(ms(24000), '就让恋爱的程序崩溃掉哦'),
      ],
    );
    expect(attached.map((l) => l.translation), [
      null,
      '可别因为突如其来的亲吻或是火热的眼神',
      '就让恋爱的程序崩溃掉哦',
    ]);
  });

  test('已缓存的歌词里署名行重复的翻译被去掉', () {
    final lines = pcLyricsFromResponse({
      'kind': 'synced',
      'lines': [
        {'timeMs': 19800, 'text': '曲：竹内まりや', 'translation': '可别因为'},
        {'timeMs': 20100, 'text': '突然のキス', 'translation': '可别因为'},
        {'timeMs': 24000, 'text': '恋のプログラム', 'translation': '就让恋爱'},
      ],
    });
    expect(lines.map((l) => l.translation), [null, '可别因为', '就让恋爱']);
  });

  test('正文重复的句子保留各自的翻译', () {
    final lines = pcLyricsFromResponse({
      'kind': 'synced',
      'lines': [
        {'timeMs': 1000, 'text': 'ラララ', 'translation': '啦啦啦'},
        {'timeMs': 2000, 'text': 'ラララ', 'translation': '啦啦啦'},
        {'timeMs': 3000, 'text': '作曲：某人', 'translation': '作曲：某人'},
      ],
    });
    expect(lines.map((l) => l.translation), ['啦啦啦', '啦啦啦', '作曲：某人']);
  });
}
