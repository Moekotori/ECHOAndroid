import 'dart:async';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/lyrics/formats/lyrics_parser.dart';
import 'package:echo_mobile/features/tag_editor/lyrics_preview.dart';
import 'package:echo_mobile/features/tag_editor/tag_advanced_fields.dart';
import 'package:echo_mobile/features/tag_editor/tag_draft.dart';
import 'package:echo_mobile/features/tag_editor/tag_editor_page.dart';
import 'package:echo_mobile/features/tag_editor/tag_fields.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 自拟的长歌词：每 4 秒一行，共 [n] 行。
String _lrc(int n) => [
  for (var i = 0; i < n; i++)
    '[${(i * 4 ~/ 60).toString().padLeft(2, '0')}:'
        '${(i * 4 % 60).toString().padLeft(2, '0')}.00]第 $i 行',
].join('\n');

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(extensions: const [EchoColors.light]),
  home: home,
);

const _track = Track(
  id: 't1',
  title: '晚班车',
  artist: '样例',
  album: '夜路',
  duration: Duration(minutes: 3),
  quality: AudioQuality.lossless('FLAC'),
  cover: CoverArt(3),
  indexKey: 'W',
);

void main() {
  testWidgets('自定义标签一次填写多值，保留原有字段并提示无效日期', (tester) async {
    final draft = TagDraft(
      const TagValues(
        {},
        extraTags: {
          'TRACKTOTAL': ['12'],
          'RELEASEDATE': ['2024-02-29'],
        },
      ),
      target: TagWriteTarget.file,
    );
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: TagAdvancedFields(
            draft: draft,
            accent: const Color(0xff8888ee),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('添加字段');
    await tap('添加自定义标签');
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.last, '轻快\n温暖');
    for (final blocked in ['title', 'totaltracks', 'A/B']) {
      await tester.enterText(fields.first, blocked);
      await tester.pumpAndSettle();
      await tap('保存');
      expect(fields, findsNWidgets(2));
      expect(draft.extraEdits, isEmpty);
    }
    await tester.enterText(fields.first, 'mood');
    await tester.pumpAndSettle();
    await tap('保存');
    expect(draft.extraEdits, {
      'MOOD': ['轻快', '温暖'],
    });
    await tap('发行日期');
    await tester.enterText(fields, '2025-02-29');
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入有效日期'), findsOneWidget);
    await tap('取消');
    expect(draft.extra('RELEASEDATE'), ['2024-02-29']);
    await tap('总轨数');
    await tester.enterText(fields, '65536');
    await tester.pumpAndSettle();
    expect(find.textContaining('1 到 65535'), findsOneWidget);
    await tester.enterText(fields, '18');
    await tester.pumpAndSettle();
    await tap('保存');
    expect(draft.extra('TRACKTOTAL'), ['18']);
  });

  group('歌词预览', () {
    Future<(ScrollController, ParsedLyrics)> pump(WidgetTester tester) async {
      final outer = ScrollController();
      final lyrics = LyricsParser.parse(_lrc(120));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              controller: outer,
              child: Column(
                children: [
                  const SizedBox(height: 900),
                  LyricsPreview(
                    lyrics: lyrics,
                    hue: 260,
                    duration: const Duration(minutes: 8),
                  ),
                  const SizedBox(height: 900),
                ],
              ),
            ),
          ),
        ),
      );
      outer.jumpTo(700);
      await tester.pump();
      return (outer, lyrics);
    }

    ScrollController inner(WidgetTester tester) => tester
        .widget<SingleChildScrollView>(
          find.descendant(
            of: find.byType(LyricsPreview),
            matching: find.byType(SingleChildScrollView),
          ),
        )
        .controller!;

    testWidgets('跟随当前行只滚动歌词框，不带动外层页面', (tester) async {
      final (outer, _) = await pump(tester);
      await tester.tap(find.text('第 3 行'));
      await tester.pumpAndSettle();
      expect(outer.offset, 700);
      expect(inner(tester).offset, greaterThan(0));
    });

    testWidgets('拖进度条跳到很远的行，目标行也能对齐到视区内', (tester) async {
      final (outer, _) = await pump(tester);
      final bar = find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
      );
      final box = tester.getRect(bar);
      // 第 100 行在 400 秒处，总长 480 秒。
      await tester.tapAt(
        Offset(box.left + box.width * 400.5 / 480, box.center.dy),
      );
      await tester.pumpAndSettle();
      expect(outer.offset, 700);
      final frame = tester.getRect(
        find.descendant(
          of: find.byType(LyricsPreview),
          matching: find.byType(ShaderMask),
        ),
      );
      final line = tester.getRect(find.text('第 100 行'));
      expect(frame.contains(line.center), isTrue);
    });

    testWidgets('手指放在歌词上拖动滚的是整页', (tester) async {
      final (outer, _) = await pump(tester);
      await tester.drag(find.text('第 1 行'), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(outer.offset, greaterThan(800));
      expect(inner(tester).offset, 0);
    });

    testWidgets('播放走表，到结尾停下回到开头，换歌词不出错', (tester) async {
      await pump(tester);
      await tester.tap(find.bySemanticsLabel('播放预览'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 9));
      expect(find.text('0:09'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('暂停预览'));
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('0:09'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });

  group('编辑页', () {
    testWidgets('ReplayGain 显示文件中的增益并接收带符号的小数', (tester) async {
      TagDraft? saved;
      await tester.pumpWidget(
        _app(
          TagEditorPage(
            track: _track,
            values: const TagValues({
              TagField.title: '晚班车',
              TagField.artist: '样例',
              TagField.trackGain: '-6.0',
              TagField.albumGain: '2.5',
            }),
            target: TagWriteTarget.file,
            onSave: (draft) async {
              saved = draft;
              return false;
            },
          ),
        ),
      );
      final row = find.byWidgetPredicate(
        (widget) => widget is TagTextRow && widget.field == TagField.trackGain,
      );
      await tester.scrollUntilVisible(
        row,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      final field = find.descendant(of: row, matching: find.byType(TextField));
      expect(tester.widget<TextField>(field).controller?.text, '-6.0');
      await tester.enterText(field, '-40.01');
      await tester.pumpAndSettle();
      expect(find.textContaining('−40 到 +20 dB'), findsOneWidget);
      await tester.enterText(field, '-4.75');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved?[TagField.trackGain], '-4.75');
      expect(saved?.changed(TagField.albumGain), isFalse);
    });

    testWidgets('封面可以移除、还原，保存只提交最后一次选择', (tester) async {
      TagDraft? saved;
      await tester.pumpWidget(
        _app(
          TagEditorPage(
            track: _track,
            values: TagValues({
              TagField.title: _track.title,
              TagField.artist: _track.artist,
            }, hasEmbeddedArtwork: true),
            target: TagWriteTarget.file,
            onSave: (draft) async {
              saved = draft;
              return false;
            },
          ),
        ),
      );
      await tester.tap(find.text('移除封面'));
      await tester.pumpAndSettle();
      expect(find.text('还原封面'), findsOneWidget);
      await tester.tap(find.text('还原封面'));
      await tester.pumpAndSettle();
      expect(find.text('还原封面'), findsNothing);
      await tester.tap(find.text('移除封面'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved?.removeArtwork, isTrue);
      expect(saved?.coverBytes, isNull);
      expect(saved?.changeCount, 1);
    });

    test('曲目编号接受原值和完整整数，拒绝分数和格式溢出', () {
      final draft = TagDraft(
        const TagValues({TagField.trackNumber: '1234'}),
        target: TagWriteTarget.file,
        format: 'M4A',
      );
      addTearDown(draft.dispose);
      draft.set(TagField.trackNumber, '02/12');
      expect(draft.problem(TagField.trackNumber), TagProblem.number);
      draft.set(TagField.trackNumber, '65536');
      expect(draft.canSave, isFalse);
      draft.set(TagField.trackNumber, '65535');
      expect(draft.canSave, isTrue);
    });

    testWidgets('保存失败留在页面，保存中禁止返回和修改草稿', (tester) async {
      final gate = Completer<bool>();
      var calls = 0;
      late TagDraft pending;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => openTagEditor(
                    context,
                    track: _track,
                    values: TagValues.fromTrack(_track),
                    target: TagWriteTarget.file,
                    onSave: (draft) {
                      calls++;
                      if (calls == 1) throw Exception('disk full');
                      pending = draft;
                      return gate.future;
                    },
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '晚班车（现场）');
      await tester.pump();

      await tester.tap(find.text('保存'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('操作失败，请重试'), findsOneWidget);
      expect(find.byType(TagEditorPage), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('保存'));
      await tester.pump();
      expect(
        tester
            .widget<AbsorbPointer>(
              find
                  .ancestor(
                    of: find.byType(TextField).first,
                    matching: find.byWidgetPredicate(
                      (widget) => widget is AbsorbPointer && widget.absorbing,
                    ),
                  )
                  .first,
            )
            .absorbing,
        isTrue,
      );
      pending.set(TagField.title, '未提交的标题');
      expect(pending[TagField.title], '晚班车（现场）');
      await tester.binding.handlePopRoute();
      // 保存中的转圈一直在动，不能等动画全部停下。
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(TagEditorPage), findsOneWidget);
      expect(find.text('放弃这些修改？'), findsNothing);

      gate.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(TagEditorPage), findsNothing);
    });
  });
}
