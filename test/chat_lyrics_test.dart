import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_bubble.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_page.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_timeline.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_clock.dart';
import 'package:echo_mobile/features/lyrics/styles/chat_style.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _s = Duration(seconds: 1);

/// 「你好」：10 s 开始，每字 0.5 s。
final _hello = LyricLine.timed(const Duration(seconds: 10), [
  const LyricWord(
    Duration(seconds: 10),
    '你',
    end: Duration(milliseconds: 10500),
  ),
  const LyricWord(
    Duration(milliseconds: 10500),
    '好',
    end: Duration(seconds: 11),
  ),
]);

void main() {
  testWidgets('正在输入的连续长英文在窄气泡内折行', (tester) async {
    final text = '${'a' * 42}Z';
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 160,
            child: ChatTypedText(
              text: text,
              sung: text.length.toDouble(),
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final bubble = tester.getRect(find.byType(ChatTypedText));
    final last = tester.getRect(find.text('Z'));
    expect(last.top, greaterThan(tester.getTopLeft(find.text('a').first).dy));
    expect(last.right, lessThanOrEqualTo(bubble.right));
  });

  test('消息样式接管整个播放页', () {
    final look = LyricsAppearance.resolve(style: '消息');
    expect(look.style, isA<ChatLyrics>());
    expect(look.style.ownsPlayer, isTrue);
  });

  test('前奏、间奏行不发成消息', () {
    for (final t in ['', '  ', '（间奏）', '(Instrumental)', '[Music]', '【前奏】']) {
      expect(isChatBreak(LyricLine(Duration.zero, t)), isTrue, reason: t);
    }
    for (final t in ['你好', '你好(remix)', '(你好) 再见']) {
      expect(isChatBreak(LyricLine(Duration.zero, t)), isFalse, reason: t);
    }
  });

  group('什么时候「正在输入」', () {
    final lines = [
      const LyricLine(Duration.zero, '（前奏）'),
      _hello,
      const LyricLine(Duration(seconds: 20), ''),
      const LyricLine(Duration(seconds: 30), '再见'),
    ];
    ChatShape at(Duration now) {
      final i = LyricsClock(lines: lines, position: () => now).indexAt(now);
      return chatShapeAt(lines, i, now, chatSungAt(lines[i], now));
    }

    test('前奏中一直在输入第一句', () {
      expect(at(_s * 5), const ChatShape(last: 0, pending: 1));
    });

    test('正在唱、唱完但离下一句还远时不输入', () {
      expect(at(const Duration(milliseconds: 10600)).pending, isNull);
      expect(at(_s * 12), const ChatShape(last: 1));
    });

    test('间奏中输入下一句', () {
      expect(at(_s * 21), const ChatShape(last: 2, pending: 3));
    });

    test('第一行开始前输入第一句', () {
      final only = [const LyricLine(Duration(seconds: 10), 'a')];
      expect(
        chatShapeAt(only, 0, _s * 3, 0),
        const ChatShape(last: -1, pending: 0),
      );
    });

    test('唱完且下一句快到时提前输入', () {
      final close = [_hello, const LyricLine(Duration(seconds: 12), 'b')];
      final now = const Duration(milliseconds: 11200);
      expect(
        chatShapeAt(close, 0, now, chatSungAt(close[0], now)),
        const ChatShape(last: 0, pending: 1),
      );
    });
  });

  test('只有行时间时按固定节奏打字', () {
    const line = LyricLine(Duration(seconds: 10), 'abcd');
    const end = Duration(seconds: 20);
    expect(chatSungAt(line, _s * 9, lineEnd: end), 0);
    expect(
      chatSungAt(line, const Duration(milliseconds: 10170), lineEnd: end),
      closeTo(2, .01),
    );
    expect(chatSungAt(line, _s * 11, lineEnd: end), 4);
  });

  group('页面', () {
    Future<({List<Duration> seeks, List<bool> likes})> pump(
      WidgetTester tester, {
      List<LyricLine>? lines,
      bool loading = false,
      Duration Function()? position,
    }) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final seeks = <Duration>[];
      final likes = <bool>[];
      final use = lines ?? sampleLyrics;
      final clock = LyricsClock(
        lines: use,
        position: position ?? () => const Duration(milliseconds: 36600),
      );
      addTearDown(clock.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: ThemeData(extensions: const [EchoColors.dark]),
          home: ChatLyricsPage(
            title: '站台',
            artist: '样例歌手',
            album: '冬天很短',
            cover: const CoverArt(9),
            hue: 286,
            lines: use,
            lyricsLoading: loading,
            clock: clock,
            playing: false,
            duration: const Duration(minutes: 3, seconds: 52),
            favorite: false,
            onFavorite: likes.add,
            onToggle: () {},
            onPrevious: () {},
            onNext: () {},
            onSeek: seeks.add,
            onClose: () {},
            onMore: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return (seeks: seeks, likes: likes);
    }

    testWidgets('只发出已经唱到的句子', (tester) async {
      await pump(tester);
      expect(find.text('傍晚的风吹过站台'), findsOneWidget);
      expect(find.text('列车还没有来'), findsOneWidget);
      expect(find.text('说今年冬天会很短'), findsNothing);
      expect(find.text('样例歌手'), findsOneWidget);
      expect(find.text('已暂停'), findsOneWidget);
    });

    testWidgets('新增消息和大跨度前后定位保留正确的气泡和跳转目标', (tester) async {
      var now = const Duration(milliseconds: 1250);
      final result = await pump(
        tester,
        lines: [
          for (var i = 0; i < 500; i++)
            LyricLine(Duration(seconds: 4 * i), '消息 $i'),
        ],
        position: () => now,
      );
      final clock = tester
          .widget<ChatLyricsPage>(find.byType(ChatLyricsPage))
          .clock;
      Future<void> move(int n) async {
        now = Duration(seconds: 4 * n + 1);
        clock.sync();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        final current = tester
            .widgetList<ChatBubble>(find.byType(ChatBubble))
            .where((b) => b.lit);
        expect(current.single.text, '消息 $n');
        expect(find.byType(ChatBubble).evaluate().length, lessThan(50));
      }

      await move(1);
      await move(352);
      await move(4);
      await tester.tap(find.text('消息 3'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(result.seeks, [const Duration(seconds: 12)]);
    });

    testWidgets('点消息跳到那句，双击收藏', (tester) async {
      final r = await pump(tester);
      await tester.tap(find.text('列车还没有来'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(r.seeks, [const Duration(seconds: 26)]);

      final first = find.text('傍晚的风吹过站台');
      await tester.tap(first);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(r.likes, [true]);
      expect(r.seeks, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('关闭动画后点回到最新直接回到最后一条消息', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(
        tester,
        lines: [
          for (var i = 0; i < 30; i++)
            LyricLine(Duration(seconds: i), '第$i条消息'),
        ],
      );
      final list = tester.widget<ListView>(find.byType(ListView));
      final scroll = list.controller!;
      scroll.jumpTo(180);
      await tester.pump();
      await tester.pump();
      expect(scroll.offset, greaterThan(60));
      await tester.tap(find.text('回到最新'));
      await tester.pump();
      expect(scroll.offset, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('长聊天只创建视口附近的消息，翻看时按需补齐', (tester) async {
      await pump(
        tester,
        lines: [
          for (var i = 0; i < 2000; i++)
            LyricLine(const Duration(days: -1), '消息 $i'),
        ],
      );
      expect(find.byType(ChatBubble).evaluate().length, lessThan(50));
      expect(find.text('消息 1999'), findsOneWidget);
      expect(find.text('消息 0'), findsNothing);
      final list = tester.widget<ListView>(find.byType(ListView));
      list.controller!.jumpTo(1400);
      await tester.pump();
      expect(find.text('消息 1999'), findsNothing);
      expect(
        find.byType(ChatBubble).evaluate().length,
        inInclusiveRange(2, 50),
      );
    });

    testWidgets('读取中与没有歌词', (tester) async {
      await pump(tester, lines: const [], loading: true);
      expect(find.text('正在读取歌词…'), findsOneWidget);
      await pump(tester, lines: const []);
      expect(find.text('这首歌还没有歌词'), findsOneWidget);
    });

    testWidgets('不带时间的歌词整首显示', (tester) async {
      await pump(
        tester,
        lines: const [
          LyricLine(Duration(days: -1), '第一句'),
          LyricLine(Duration(days: -1), '第二句'),
        ],
      );
      expect(find.text('第一句'), findsOneWidget);
      expect(find.text('第二句'), findsOneWidget);
    });
  });
}
