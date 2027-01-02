import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_style.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/lyrics/word_effect.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  test('罗马音按音节对齐，短音节不会提前点亮下一字', () {
    const line = LyricLine(Duration.zero, '无法，去', romanization: 'mou fa heoi');
    expect(line.pronunciationOffsets(), [0.0, 4.0, 7.0, 7.0, 11.0]);
    const joined = LyricLine(Duration.zero, '夏空', romanization: 'natsuzora');
    expect(joined.pronunciationOffsets(), isNull);
    final grouped = LyricLine.timed(Duration.zero, [
      LyricWord(ms(0), '今日'),
      LyricWord(ms(400), 'は'),
    ], romanization: 'kyou wa');
    expect(grouped.pronunciationOffsets(), [0.0, 2.5, 5.0, 7.0]);
  });

  final line = LyricLine.timed(ms(1000), [
    LyricWord(ms(1000), '风', end: ms(1400)),
    LyricWord(ms(1400), '还在'),
    LyricWord(ms(2000), '吹'),
  ]);

  test('逐字时间拼出整行文字', () {
    expect(line.text, '风还在吹');
    expect(line.hasWords, isTrue);
  });

  test('已唱字符数在词内插值，缺省结束时间取下一词或行尾', () {
    expect(line.sungChars(ms(500)), 0);
    expect(line.sungChars(ms(1200)), closeTo(.5, 1e-9));
    // 「还在」无结束时间，到下一词 2000 为止，两个字在 600 ms 内唱完。
    expect(line.sungChars(ms(1700)), closeTo(1 + 2 * .5, 1e-9));
    // 最后一词用行尾补齐。
    expect(line.sungChars(ms(2500), lineEnd: ms(3000)), closeTo(3.5, 1e-9));
    expect(line.sungChars(ms(9000), lineEnd: ms(3000)), 4);
    // 没有行尾时按 600 ms 兜底。
    expect(line.sungChars(ms(2300)), closeTo(3.5, 1e-9));
  });

  test('尾音只认写明的时长，缺省到行尾的最后一个词不算', () {
    final held = LyricLine.timed(ms(0), [
      LyricWord(ms(0), '风', end: ms(300)),
      LyricWord(ms(300), '还在', end: ms(2000)),
      LyricWord(ms(2000), '吹'),
    ]);
    expect(held.heldChars(), {1, 2});
    expect(line.heldChars(), isEmpty);
  });

  Widget host(ValueNotifier<double>? sung, WordEffect effect, {String? text}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 300,
            child: LyricText(
              LyricLineState(
                text: text ?? line.text,
                index: 0,
                offset: 0,
                fontSize: 20,
                surface: const LyricsSurface(
                  ink: Color(0xFFFFFFFF),
                  dim: Color(0xFFFFFFFF),
                  accent: Color(0xFFFFB4A8),
                ),
                sweep: sung,
                effect: effect,
                holds: const {1, 2},
              ),
            ),
          ),
        ),
      );

  testWidgets('重复字素只排版一次，晕彩仍保留每个位置的颜色', (tester) async {
    final sung = ValueNotifier(3.0);
    addTearDown(sung.dispose);
    const text = 'ab ab ab ab ab ab ab ab';
    await tester.pumpWidget(host(sung, WordEffect.flow, text: text));
    final render = tester.allRenderObjects
        .whereType<RenderLyricGlyphs>()
        .single;
    expect(render.debugGlyphPainterCount, 4);
    await tester.pumpWidget(host(sung, WordEffect.aurora, text: text));
    expect(render.debugGlyphPainterCount, 18);
    await tester.pumpWidget(host(sung, WordEffect.rise, text: text));
    expect(render.debugGlyphPainterCount, 4);
  });

  testWidgets('三种效果逐字推进只重绘不重新排版', (tester) async {
    final sung = ValueNotifier(0.0);
    addTearDown(sung.dispose);
    for (final effect in WordEffect.values) {
      sung.value = 0;
      await tester.pumpWidget(host(sung, effect));
      final render = tester.allRenderObjects
          .whereType<RenderLyricGlyphs>()
          .single;
      expect(render.size.width, greaterThan(0));
      for (final v in [.5, 1.5, 2.2, 3.0, 4.0]) {
        sung.value = v;
        expect(render.debugNeedsPaint, isTrue);
        expect(render.debugNeedsLayout, isFalse);
        await tester.pump();
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('长逐字歌词换行，播放到后半句时仍只重绘', (tester) async {
    final sung = ValueNotifier(3.0);
    addTearDown(sung.dispose);
    await tester.pumpWidget(host(sung, WordEffect.ink));
    final short = tester.getSize(find.byType(LyricText));
    const words = 'A long lyric wraps around the available width. ';
    final text = words * 4;
    for (final effect in WordEffect.values) {
      sung.value = 3;
      await tester.pumpWidget(host(sung, effect, text: text));
      final render = tester.allRenderObjects
          .whereType<RenderLyricGlyphs>()
          .single;
      expect(render.size.height, greaterThan(short.height * 2));
      sung.value = text.length / 2;
      expect(render.debugNeedsPaint, isTrue);
      expect(render.debugNeedsLayout, isFalse);
      await tester.pump();
      sung.value = text.length.toDouble();
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets('逐字歌词和普通歌词使用同一套系统文字尺寸与行距', (tester) async {
    final sung = ValueNotifier(5.0);
    addTearDown(sung.dispose);
    const text = '长歌词加上 English words\n🎵 第二行也会按屏幕宽度折行';
    Widget show(ValueNotifier<double>? progress) => MediaQuery(
      data: const MediaQueryData(
        boldText: true,
        textScaler: TextScaler.linear(1.3),
        lineHeightScaleFactorOverride: 1.8,
        letterSpacingOverride: 3,
        wordSpacingOverride: 8,
      ),
      child: host(progress, WordEffect.flow, text: text),
    );
    await tester.pumpWidget(show(null));
    final plainHeight = tester.getSize(find.byType(LyricText)).height;
    await tester.pumpWidget(show(sung));
    expect(tester.getSize(find.byType(LyricText)).height, plainHeight);
    expect(tester.takeException(), isNull);
  });
}
