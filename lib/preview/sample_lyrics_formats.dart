import 'dart:convert';

/// 样例模式「导入歌词文件」可选的各格式文件。同一段自拟歌词按各格式写出，
/// 用来对照解析与预览效果。
final sampleLyricsFiles = <String, String>{
  '晚班车.lrc': _lrc(enhanced: false),
  '晚班车.elrc': _lrc(enhanced: true),
  '晚班车.yrc': _yrc(),
  '晚班车.qrc': _qrc(),
  '晚班车.krc': _krc(),
  '晚班车.ttml': _ttml(),
  '晚班车.srt': _srt(),
  '晚班车.vtt': _vtt(),
  '晚班车.ass': _ass(),
  '晚班车.smi': _sami(),
  '晚班车.json': _json(),
  '晚班车.txt': _lines.map((l) => l.$2).join('\n'),
};

/// (开始毫秒, 歌词, 译文)
const _lines = <(int, String, String)>[
  (2000, '站牌下的灯一盏盏亮起', 'The stop lights flicker on one by one'),
  (7600, '最后一班车慢慢靠近', 'The last bus slowly pulls in'),
  (13200, '车窗上写着我们的名字', 'Our names traced on the window glass'),
  (18800, '雾气散了又重新聚起', 'The mist fades, then gathers again'),
  (24400, '城市在身后轻轻合上', 'The city softly closes behind us'),
  (30000, '你说明天还会是晴天', 'You say tomorrow will be clear'),
  (35600, '我数着路灯一路向前', 'I count the street lamps all the way'),
  (41200, '直到终点也不肯说再见', 'Not saying goodbye, even at the end'),
];

const _span = 5200;

/// 每个字的开始与时长：前面的字短，最后一个字拖长。
List<(String, int, int)> _chars((int, String, String) line) {
  final chars = line.$2.split('');
  final step = (_span * .72 / chars.length).round();
  return [
    for (var i = 0; i < chars.length; i++)
      (
        chars[i],
        line.$1 + i * step,
        i == chars.length - 1 ? _span - i * step - 200 : step,
      ),
  ];
}

String _clock(int ms, {String sep = '.', bool hours = false, int frac = 2}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = ms ~/ 3600000, m = ms ~/ 60000 % 60, s = ms ~/ 1000 % 60;
  final f = frac == 3
      ? (ms % 1000).toString().padLeft(3, '0')
      : two(ms % 1000 ~/ 10);
  return '${hours ? '$h:' : ''}${two(m)}:${two(s)}$sep$f';
}

String _lrc({required bool enhanced}) => [
  '[ti:晚班车]',
  '[ar:ECHO 样例]',
  for (final l in _lines) ...[
    enhanced
        ? '[${_clock(l.$1)}]${_chars(l).map((c) => '<${_clock(c.$2)}>${c.$1}').join()}'
        : '[${_clock(l.$1)}]${l.$2}',
    '[${_clock(l.$1)}]${l.$3}',
  ],
].join('\n');

String _yrc() => [
  for (final l in _lines)
    '[${l.$1},$_span]${_chars(l).map((c) => '(${c.$2},${c.$3},0)${c.$1}').join()}',
].join('\n');

String _qrc() => [
  for (final l in _lines)
    '[${l.$1},$_span]${_chars(l).map((c) => '${c.$1}(${c.$2},${c.$3})').join()}',
].join('\n');

String _krc() {
  final language = base64.encode(
    utf8.encode(
      jsonEncode({
        'content': [
          {
            'type': 1,
            'lyricContent': [
              for (final l in _lines) [l.$3],
            ],
          },
        ],
      }),
    ),
  );
  return [
    '[language:$language]',
    for (final l in _lines)
      '[${l.$1},$_span]${_chars(l).map((c) => '<${c.$2 - l.$1},${c.$3},0>${c.$1}').join()}',
  ].join('\n');
}

String _ttml() {
  String t(int ms) => _clock(ms, frac: 3);
  return [
    '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">',
    '  <body><div>',
    for (final l in _lines)
      '    <p begin="${t(l.$1)}" end="${t(l.$1 + _span)}">'
          '${_chars(l).map((c) => '<span begin="${t(c.$2)}" end="${t(c.$2 + c.$3)}">${c.$1}</span>').join()}'
          '<span ttm:role="x-translation" xml:lang="en">${l.$3}</span></p>',
    '  </div></body>',
    '</tt>',
  ].join('\n');
}

String _srt() => [
  for (var i = 0; i < _lines.length; i++)
    '${i + 1}\n'
        '${_clock(_lines[i].$1, sep: ',', hours: true, frac: 3)} --> '
        '${_clock(_lines[i].$1 + _span, sep: ',', hours: true, frac: 3)}\n'
        '${_lines[i].$2}',
].join('\n\n');

String _vtt() => [
  'WEBVTT',
  for (final l in _lines)
    '${_clock(l.$1, frac: 3)} --> ${_clock(l.$1 + _span, frac: 3)}\n'
        '${_chars(l).indexed.map((e) => e.$1 == 0 ? e.$2.$1 : '<${_clock(e.$2.$2, frac: 3)}>${e.$2.$1}').join()}',
].join('\n\n');

String _ass() => [
  '[Script Info]',
  'Title: 晚班车',
  '',
  '[Events]',
  'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
  for (final l in _lines)
    'Dialogue: 0,${_clock(l.$1, hours: true)},${_clock(l.$1 + _span, hours: true)},Default,,0,0,0,,'
        '${_chars(l).map((c) => '{\\k${c.$3 ~/ 10}}${c.$1}').join()}',
].join('\n');

String _sami() => [
  '<SAMI><HEAD><TITLE>晚班车</TITLE></HEAD><BODY>',
  for (final l in _lines)
    '<SYNC Start=${l.$1}><P Class=ZHCN>${l.$2}<P Class=ENUS>${l.$3}',
  '</BODY></SAMI>',
].join('\n');

String _json() => const JsonEncoder.withIndent('  ').convert({
  'lines': [
    for (final l in _lines)
      {'startMs': l.$1, 'text': l.$2, 'translation': l.$3},
  ],
});
