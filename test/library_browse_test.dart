import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('曲库多关键词与筛选叠加且只显示匹配曲目', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('曲库'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byIcon(Icons.search_rounded).last);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '  BLUE   miles  ');
    await tester.pump();
    final rows = tester.widgetList<TrackTile>(find.byType(TrackTile));
    expect(rows.map((row) => row.track.title), contains('So What'));
    expect(rows.every((row) => row.track.artist == 'Miles Davis'), isTrue);
    await tester.tap(find.bySemanticsLabel('排序与筛选'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('AAC'));
    await tester.tap(find.text('应用'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('没有符合条件的曲目'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('清除筛选.*AAC')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '  BLUE   miles  ',
    );
    expect(find.text('So What'), findsOneWidget);
  });

  testWidgets('双箭头能组合排序和筛选，取消编辑保留结果，空结果可恢复', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await step();
    }

    final options = find.bySemanticsLabel('排序与筛选');
    final rows = find.byType(TrackTile);
    String firstTitle() => tester.widget<TrackTile>(rows.first).track.title;

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(const EchoApp(preview: true));
    await step();
    await tap(find.bySemanticsLabel('曲库'));
    expect(find.text('筛选'), findsNothing);
    await tap(options);
    expect(
      tester.getSize(find.widgetWithText(FilledButton, '应用')).width,
      lessThan(80),
    );
    expect(find.text('文件格式 · 可多选'), findsOneWidget);
    expect(find.text('采样率'), findsOneWidget);
    await tap(find.text('时长').first);
    await tap(find.text('升序'));
    await tap(find.text('仅收藏'));
    expect(find.text('5 首'), findsOneWidget);
    await tap(find.text('应用'));
    final durations = tester
        .widgetList<TrackTile>(rows)
        .map((tile) => tile.track.duration)
        .toList();
    expect(durations, hasLength(5));
    expect(durations, orderedEquals([...durations]..sort()));
    expect(firstTitle(), 'Weird Fishes/Arpeggi');

    await tap(options);
    await tap(find.text('AAC'));
    await tester.binding.handlePopRoute();
    await step();
    expect(firstTitle(), 'Weird Fishes/Arpeggi');

    await tap(options);
    await tap(find.text('AAC'));
    expect(find.text('0 首'), findsOneWidget);
    await tap(find.text('应用'));
    expect(find.text('没有符合条件的曲目'), findsOneWidget);
    await tap(find.text('清除筛选'));
    final allTracks = SampleLibrary().deviceTracks;
    final shortest = allTracks
        .map((t) => t.duration)
        .reduce((a, b) => a < b ? a : b);
    expect(tester.widget<TrackTile>(rows.first).track.duration, shortest);
    await tap(options);
    await tap(find.text('重置'));
    expect(
      find.text(
        tester.element(find.text('重置')).l10n.trackCount(allTracks.length),
      ),
      findsOneWidget,
    );
    await tap(find.text('应用'));
    expect(firstTitle(), allTracks.first.title);

    await tap(options);
    await tap(find.text('更多排序'));
    await tap(find.text('音质'));
    await tester.ensureVisible(find.text('全部 20 种'));
    await tap(find.text('全部 20 种'));
    await tester.ensureVisible(find.text('TAK'));
    await tap(find.text('TAK'));
    expect(find.text('1 首'), findsOneWidget);
    await tap(find.text('应用'));
    expect(firstTitle(), 'Idioteque');
    expect(find.text('TAK'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('清除筛选.*TAK')), findsOneWidget);
    await tap(find.text('TAK'));
    expect(find.text('TAK'), findsNothing);
    expect(rows.evaluate().length, greaterThan(1));
    expect(tester.getSemantics(options).value, contains('音质'));
  });
}
