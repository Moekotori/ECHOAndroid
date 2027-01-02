import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/device_lyrics.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> line(
  int? start,
  String text, {
  List<(int, int?, String)> words = const [],
  String? translation,
  bool background = false,
}) => {
  'startMs': start,
  'endMs': null,
  'text': text,
  'translation': translation,
  'romanization': null,
  'kana': null,
  'speaker': null,
  'speakerId': null,
  'background': background,
  'words': [
    for (final (s, e, t) in words) {'startMs': s, 'endMs': e, 'text': t},
  ],
  'alternateTexts': [],
};

Map<String, Object?> preview(List<Map<String, Object?>> lines) => {
  'format': 'lrc',
  'synced': lines.any((l) => l['startMs'] != null),
  'offsetMs': 0,
  'metadata': <String, String>{},
  'lines': lines,
};

Map<String, Object?> doc(String name, Map<String, Object?>? preview) => {
  'name': name,
  'text': '',
  'preview': preview,
  'encoding': null,
  'lossy': false,
};

class _Library implements LocalMusicLibrary {
  _Library({
    this.embedded,
    this.files = const {},
    this.roles = const {},
    this.companions = const {},
  });

  final Map<String, Object?>? embedded;
  final Map<String, Map<String, Object?>?> files;
  final Map<String, String> roles;
  final Map<String, Map<String, String?>> companions;
  int reads = 0;

  @override
  Future<LocalTrackLyrics> readTrackLyrics(String trackId) async {
    reads++;
    if (trackId == 'missing') throw StateError('not indexed');
    return LocalTrackLyrics.fromMap({
      'embedded': embedded == null ? null : doc('Embedded', embedded),
      'embeddedReadFailed': false,
      'files': [
        for (final p in files.keys)
          {'path': p, 'role': roles[p] ?? 'primary', ...?companions[p]},
      ],
      'directoryComplete': true,
    });
  }

  @override
  Future<LocalLyricsDocument> readLyricsFile(
    String trackId,
    String path,
  ) async {
    final p = files[path];
    if (p == null) throw StateError('unreadable');
    return LocalLyricsDocument.fromMap(doc(path, p));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track track(String id) => Track(
  id: id,
  title: id,
  artist: '',
  album: '',
  duration: Duration.zero,
  quality: const AudioQuality.lossless('FLAC'),
  cover: const CoverArt(1),
  indexKey: '#',
);

void main() {
  test('Android 双行 LRC 可按原文时钟点亮罗马音，明确标注的翻译不参与推断', () {
    final data = preview([
      line(
        1000,
        '君の歌',
        translation: 'kimi no uta',
        words: [(1000, 2000, '君'), (2000, 3000, 'の'), (3000, 4000, '歌')],
      ),
    ]);
    LyricLine read(String format) => DeviceLyrics.displayLines(
      LocalLyricsPreview.fromMap({...data, 'format': format}),
    ).single;
    for (final format in ['lrc', 'enhancedLrc']) {
      final row = read(format).retimed((at) => at + const Duration(seconds: 1));
      expect(row.translation, 'kimi no uta');
      expect(row.displayReading, 'kimi no uta');
      expect(row.pronunciationOffsets(), [0, 5, 8, 11]);
      expect(row.companions(showPronunciation: true, showTranslation: true), [
        'kimi no uta',
      ]);
      expect(row.copyWith(translation: 'mori no uta').displayReading, isNull);
    }
    expect(read('json').displayReading, isNull);
    expect(read('ttml').displayReading, isNull);
  });

  test('内嵌 LRC 恢复逐字后仍可识别双行读音', () async {
    final repeated = preview([
      for (var i = 0; i < 4; i++)
        line(i * 500, 'あおいね', translation: 'a o i ne'),
      for (var i = 0; i < 4; i++)
        line(2000 + i * 500, 'しろいね', translation: 'shi ro i ne'),
    ]);
    final source = DeviceLyrics(
      _Library(embedded: repeated),
      priority: () => '内嵌歌词',
    );
    final lines = await source.load(track('repeated'));
    expect(lines.map((l) => l.displayReading), ['a o i ne', 'shi ro i ne']);
    expect(lines.first.words, hasLength(4));
  });

  test('Android 未标角色的日文三行词优先取中文译文，明确标记的格式保持原角色', () {
    final data = preview([
      {
        ...line(1000, '赤い箱', translation: 'a ka i ha ko'),
        'romanization': '红盒子',
      },
    ]);
    final row = DeviceLyrics.displayLines(
      LocalLyricsPreview.fromMap(data),
    ).single;
    expect(row.secondaryCaption(''), '红盒子');
    expect(row.pronunciation, 'a ka i ha ko');
    data['format'] = 'ttml';
    expect(
      DeviceLyrics.displayLines(
        LocalLyricsPreview.fromMap(data),
      ).single.translation,
      'a ka i ha ko',
    );
  });

  final embedded = preview([line(1000, '内嵌')]);
  final timedFile = preview([
    line(2000, '风还在', words: [(2000, 2300, '风'), (2300, null, '还在')]),
    line(4000, '吹'),
  ]);

  test('内嵌歌词按字时间重复整句时恢复逐字，同名文件保持原样', () async {
    final repeated = preview([
      for (var word = 0; word < 7; word++) line(1000 + word * 160, '他想知道那是谁'),
      for (var word = 0; word < 7; word++) line(3000 + word * 200, '为何总沉默寡言'),
      for (var repeat = 0; repeat < 4; repeat++)
        line(6000 + repeat * 1500, '继续唱吧'),
    ]);
    final library = _Library(embedded: repeated, files: {'song.lrc': repeated});
    var priority = '内嵌歌词';
    final lyrics = DeviceLyrics(library, priority: () => priority);
    final lines = await lyrics.load(track('repeated'));
    expect(lines.map((line) => line.text), [
      '他想知道那是谁',
      '为何总沉默寡言',
      ...List.filled(4, '继续唱吧'),
    ]);
    expect(lines.first.words.map((word) => word.text).join(), '他想知道那是谁');
    expect(lines.first.words[1].start.inMilliseconds, 1160);
    expect(lines[1].words.last.start.inMilliseconds, 4200);

    priority = '同名 .lrc 文件';
    expect(await lyrics.load(track('repeated')), hasLength(18));
  });

  test('默认内嵌优先，逐字时间转成可高亮的行', () async {
    final lib = _Library(embedded: embedded, files: {'a.lrc': timedFile});
    var priority = '内嵌歌词';
    final source = DeviceLyrics(lib, priority: () => priority);

    expect((await source.load(track('t'))).single.text, '内嵌');

    priority = '同名 .lrc 文件';
    final lines = await source.load(track('t'));
    expect(lines.first.hasWords, isTrue);
    expect(lines.first.words.last.text, '还在');
    expect(lines.last.hasWords, isFalse);
  });

  test('优先来源读不到或没有时间轴时换下一个', () async {
    final plain = preview([line(null, '没有时间')]);
    final lib = _Library(embedded: plain, files: {'a.lrc': timedFile});
    final source = DeviceLyrics(lib, priority: () => '内嵌歌词');
    expect((await source.load(track('t'))).length, 2);

    final broken = _Library(embedded: embedded, files: {'a.lrc': null});
    final fileFirst = DeviceLyrics(broken, priority: () => '同名 .lrc 文件');
    expect((await fileFirst.load(track('t'))).single.text, '内嵌');
  });

  test('普通同名 LRC 不遮挡逐字文件，逐字文件仍使用自己的译文', () async {
    final library = _Library(
      embedded: embedded,
      files: {
        'song.lrc': preview([line(2000, '风还在')]),
        'Other Title.qrc': preview([
          line(1000, '错误版本', words: [(1000, 2000, '错误版本')]),
        ]),
        'song.echo-lyrics.json': timedFile,
        'song.zh.lrc': preview([line(2000, 'The wind remains')]),
      },
      roles: {'song.zh.lrc': 'translation'},
      companions: {
        'song.echo-lyrics.json': {'translationPath': 'song.zh.lrc'},
      },
    );
    final lines = await DeviceLyrics(
      library,
      priority: () => '同名 .lrc 文件',
    ).load(track('song'));
    expect(lines.first.hasWords, isTrue);
    expect(lines.first.translation, 'The wind remains');
  });

  test('跳过空歌词和坏文件，后续同名文件使用自己的译文', () async {
    final lib = _Library(
      embedded: preview([line(0, '')]),
      files: {
        'song.lrc': null,
        'song.t.lrc': preview([line(2000, '错误版本译文')]),
        'lyrics/song.lrc': timedFile,
        'lyrics/song.t.lrc': preview([line(2100, '正确版本译文')]),
      },
      roles: {'song.t.lrc': 'translation', 'lyrics/song.t.lrc': 'translation'},
      companions: {
        'lyrics/song.lrc': {'translationPath': 'lyrics/song.t.lrc'},
      },
    );
    final source = DeviceLyrics(lib, priority: () => '内嵌歌词');
    final lines = await source.load(track('t'));
    expect(lines.first.text, '风还在');
    expect(lines.first.translation, '正确版本译文');
  });

  test('没有同步歌词时显示本机无时间轴的正文', () async {
    final lib = _Library(embedded: preview([line(null, '纯文本')]));
    final source = DeviceLyrics(lib, priority: () => '内嵌歌词');
    final lyric = (await source.load(track('t'))).single;
    expect(lyric.at.isNegative, isTrue);
    expect(lyric.text, '纯文本');
  });

  test('早一行不能拿走下一行的精确译文时间', () async {
    final lib = _Library(
      files: {
        'song.lrc': preview([line(1000, 'A'), line(1100, 'B')]),
        'song.t.lrc': preview([line(1100, 'B translation')]),
      },
      roles: {'song.t.lrc': 'translation'},
    );
    final source = DeviceLyrics(lib, priority: () => '同名 .lrc 文件');
    final lines = await source.load(track('t'));
    expect(lines.map((line) => line.translation), [null, 'B translation']);
  });

  test('时差 350 毫秒内每条译文只配一次、配给最近的行，纯文本罗马音按有效正文行补齐', () async {
    final lib = _Library(
      files: {
        'song.lrc': preview([
          line(1000, 'A'),
          line(1030, ''),
          line(1100, 'B'),
          line(2000, 'C'),
        ]),
        'song.t.lrc': preview([line(1080, 'first'), line(1650, 'third')]),
        'song.r.txt': preview([
          line(null, 'a'),
          line(null, 'b'),
          line(null, 'c'),
        ]),
      },
      roles: {'song.t.lrc': 'translation', 'song.r.txt': 'romanization'},
    );
    final source = DeviceLyrics(lib, priority: () => '同名 .lrc 文件');
    final lines = await source.load(track('t'));
    // 1080 的译文离 B（1100）比离 A（1000）近，归 B。
    expect(lines.map((line) => line.translation), [
      null,
      null,
      'first',
      'third',
    ]);
    expect(lines.map((line) => line.romanization), ['a', null, 'b', 'c']);
  });

  test('网络歌词随设置启用，网络缺失时回退到本机', () async {
    final library = _Library(embedded: embedded);
    var enabled = false;
    var reads = 0;
    final source = DeviceLyrics(
      library,
      priority: () => '网络歌词',
      onlineEnabled: () => enabled,
      readOnline: (id) async {
        reads++;
        return id == 't'
            ? LocalLyricsPreview.fromMap(preview([line(1000, '网络')]))
            : null;
      },
    );

    expect((await source.load(track('t'))).single.text, '内嵌');
    expect(reads, 0);
    enabled = true;
    expect((await source.load(track('t'))).single.text, '网络');
    expect((await source.load(track('fallback'))).single.text, '内嵌');
    expect(reads, 2);
  });

  test('重播时重新查询离线空结果和网络优先的本地回退', () async {
    for (final local in [null, embedded]) {
      bool available = false;
      var onlineReads = 0;
      final source = DeviceLyrics(
        _Library(embedded: local),
        priority: () => '网络歌词',
        onlineEnabled: () => true,
        readOnline: (_) async {
          onlineReads++;
          return available
              ? LocalLyricsPreview.fromMap(preview([line(1000, '网络')]))
              : null;
        },
      );
      final song = track('offline');
      expect(
        (await source.load(song)).map((line) => line.text),
        local == null ? isEmpty : ['内嵌'],
      );
      available = true;
      expect((await source.load(song)).single.text, '网络');
      expect((await source.load(song)).single.text, '网络');
      expect(onlineReads, 2);
    }
  });

  test('关闭网络查询后仍能播放该曲已有的网络歌词', () async {
    var networkReads = 0;
    final source = DeviceLyrics(
      _Library(),
      priority: () => '内嵌歌词',
      onlineEnabled: () => false,
      readOnline: (_) async {
        networkReads++;
        return null;
      },
      readCachedOnline: (_) async =>
          LocalLyricsPreview.fromMap(preview([line(1000, '已缓存')])),
    );
    expect((await source.load(track('song'))).single.text, '已缓存');
    expect(networkReads, 0);
  });

  test('手动选择优先于网络，清除选择后恢复自动匹配', () async {
    final library = _Library(embedded: embedded);
    LocalLyricsDocument? selected = LocalLyricsDocument.fromMap(
      doc('picked.lrc', preview([line(1000, '手动')])),
    );
    var onlineReads = 0;
    final source = DeviceLyrics(
      library,
      priority: () => '网络歌词',
      onlineEnabled: () => true,
      readSelection: (_) async => selected,
      readOnline: (_) async {
        onlineReads++;
        return LocalLyricsPreview.fromMap(preview([line(1000, '网络')]));
      },
      readPersonalOffset: (_) async => 100,
    );
    final song = track('t');
    final selectedLine = (await source.load(song)).single;
    expect(selectedLine.text, '手动');
    expect(selectedLine.at.inMilliseconds, 1100);
    expect(onlineReads, 0);
    selected = null;
    source.invalidate(song.id);
    expect((await source.load(song)).single.text, '网络');
    expect(onlineReads, 1);
  });

  test('同名翻译文件按时间补进主歌词', () async {
    final lib = _Library(
      files: {
        'a.lrc': timedFile,
        'a.zh.lrc': preview([line(2000, 'the wind')]),
      },
      roles: {'a.zh.lrc': 'translation'},
    );
    final lines = await DeviceLyrics(
      lib,
      priority: () => '内嵌歌词',
    ).load(track('t'));
    expect(lines.first.translation, 'the wind');
    expect(lines.first.hasWords, isTrue);
    expect(lines.last.translation, isNull);
  });

  test('逐字拼不出整行时退回整行，背景和声保留，按时间排序', () {
    final lines = DeviceLyrics.toLines(
      LocalLyricsPreview.fromMap(
        preview([
          line(3000, 'b', words: [(3000, null, 'x')]),
          line(1000, 'a'),
          line(2000, 'oh', background: true),
        ]),
      ),
    );
    expect([for (final l in lines) l.text], ['a', 'oh', 'b']);
    expect(lines[1].background, isTrue);
    expect(lines.last.hasWords, isFalse);
  });

  test('显示文字和分词仅空格不同，保留原文及所有词时间', () {
    final lines = DeviceLyrics.toLines(
      LocalLyricsPreview.fromMap(
        preview([
          line(
            1000,
            'Never　mind',
            words: [(1000, 1350, 'Never'), (1400, 1800, 'mind')],
          ),
        ]),
      ),
    );
    expect(lines.single.text, 'Never　mind');
    expect(lines.single.words.map((word) => word.text), ['Never　', 'mind']);
    expect(lines.single.words.last.start.inMilliseconds, 1400);
    expect(lines.single.words.last.end?.inMilliseconds, 1800);
  });

  test('结果按曲目缓存，读失败不缓存', () async {
    final lib = _Library(embedded: embedded);
    final source = DeviceLyrics(lib, priority: () => '内嵌歌词');
    await source.load(track('t'));
    await source.load(track('t'));
    expect(lib.reads, 1);

    await expectLater(source.load(track('missing')), throwsStateError);
    await expectLater(source.load(track('missing')), throwsStateError);
    expect(lib.reads, 3);
  });

  test(
    'two-point correction scales song timing and leaves the original anchors available',
    () async {
      final lib = _Library(
        embedded: preview([
          line(1000, 'first', words: [(1000, 1500, 'first')]),
          line(11000, 'last', words: [(11000, 12000, 'last')]),
        ]),
      );
      final source = DeviceLyrics(
        lib,
        priority: () => '内嵌歌词',
        readPersonalOffset: (_) async => 100,
        readCalibration: (_) async => {
          'lyricStart': 1000,
          'lyricEnd': 11000,
          'audioStart': 1900,
          'audioEnd': 13900,
        },
      );
      final lines = await source.load(track('calibrated'));
      expect(lines.map((line) => line.at.inMilliseconds), [2000, 14000]);
      expect(lines.first.sourceAt?.inMilliseconds, 1000);
      expect(lines.first.words.single.end?.inMilliseconds, 2600);
      expect(lines.last.words.single.end?.inMilliseconds, 15200);
    },
  );
}
