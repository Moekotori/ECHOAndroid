import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_alignment.dart';
import 'package:echo_mobile/features/lyrics/lyrics_alignment_dialog.dart';
import 'package:echo_mobile/features/lyrics/lyrics_edit.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  LyricsEdit draft() => LyricsEdit(
    selected: null,
    originalTime: (ms) => ms,
    current: const [
      LyricLine(
        Duration.zero,
        '你好',
        translation: 'Hello',
        romanization: 'ni hao',
      ),
      LyricLine(Duration(milliseconds: 600), '和声', background: true),
      LyricLine(
        Duration(seconds: 2),
        '朋友',
        words: [LyricWord(Duration(seconds: 2), '朋友')],
      ),
      LyricLine(Duration(seconds: 4), '保留原行'),
    ],
  );
  Map<String, Object> timing(int index) => {
    'index': index,
    'ends': Int32List.fromList([1, 2]),
    'startsMs': Int32List.fromList([100, 300]),
    'endsMs': Int32List.fromList([300, 500]),
  };

  test('对齐只补主唱的缺失时间，保留译文、注音、和声和原有逐字', () {
    final input = LyricsAlignment(draft());
    expect(input.input.map((e) => e['text']), ['你好', '朋友', '保留原行']);
    final result = input.merge([timing(0), timing(1)]);
    expect(result.count, 1);
    final lines = jsonDecode(result.json)['lines'];
    expect(lines[0]['translation'], 'Hello');
    expect(lines[0]['romanization'], 'ni hao');
    expect(lines[0]['words'][1], {'text': '好', 'start': 300, 'end': 500});
    expect(lines[1]['background'], true);
    expect(lines[2]['words'].single['start'], 2000);
    expect(lines[3]['start'], 4000);
    expect(lines[3]['words'], isEmpty);
    expect(input.draft.alignmentRows.first['words'], isEmpty);
  });
  test('无可信结果不生成新版本，纯文本缺行仍保留', () {
    expect(() => LyricsAlignment(draft()).merge([]), throwsFormatException);
    final data = LyricsAlignment(
      LyricsEdit(
        selected: null,
        originalTime: (ms) => ms,
        current: const [
          LyricLine(LyricLine.untimed, '你好'),
          LyricLine(LyricLine.untimed, '未对齐'),
        ],
      ),
    );
    final rows = jsonDecode(data.merge([timing(0)]).json)['lines'];
    expect(rows[1]['start'], greaterThan(0));
    expect(rows[1]['words'], isEmpty);
  });

  for (final cancel in [false, true]) {
    testWidgets(cancel ? '切歌会取消生成并丢弃迟到的响应' : '确认下载、预览、保存，按编辑写入以便恢复', (t) async {
      const channel = MethodChannel('app.echo.platform/library');
      final changes = ValueNotifier(true);
      final result = Completer<List<Object?>>();
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'lyricAlignmentStatus') return 'download';
        if (call.method == 'alignLyrics') {
          expect(call.arguments['download'], true);
          return result.future;
        }
        if (call.method == 'saveLyricsSelection') {
          expect(call.arguments['edited'], true);
        }
        return null;
      });
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLyricsAlignment(
                  context,
                  trackId: 'x',
                  title: 'Test',
                  current: () => changes.value,
                  changes: changes,
                  draft: draft(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(calls, ['lyricAlignmentStatus']);
      await t.tap(find.text('下载并对齐'));
      await t.pump();
      if (cancel) changes.value = false;
      result.complete([timing(0)]);
      await t.pumpAndSettle();
      expect(calls, isNot(contains('saveLyricsSelection')));
      if (cancel) {
        expect(calls.last, 'cancelLyricAlignment');
        expect(find.textContaining('已切歌'), findsOneWidget);
      } else {
        expect(find.textContaining('你好'), findsOneWidget);
        await t.tap(find.text('保存'));
        await t.pumpAndSettle();
        expect(calls.last, 'saveLyricsSelection');
      }
    });
  }
}
