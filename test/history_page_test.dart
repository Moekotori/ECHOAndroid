import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/history/history_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_history.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 样例数据和页面共用的「现在」，日期分组不随运行当天变化。
final _now = DateTime(2026, 12, 1, 21);

/// 记下每次榜单请求的参数。
class _RecordingSource implements ListeningHistorySource {
  final _inner = SampleListeningHistory(now: _now);
  final calls =
      <(ListeningRange, ListeningRankKind, ListeningRankOrder, int)>[];

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<ListeningReport> report(ListeningRange range) => _inner.report(range);

  @override
  Future<ListeningRanking> ranking(
    ListeningRange range,
    ListeningRankKind kind, {
    ListeningRankOrder order = ListeningRankOrder.plays,
    int limit = 10,
  }) {
    calls.add((range, kind, order, limit));
    return _inner.ranking(range, kind, order: order, limit: limit);
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  testWidgets('听歌记录：时段、排行榜切换与展开', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = _RecordingSource();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HistoryPage(source: source, clock: () => _now),
        ),
      ),
    );
    await settle(tester);

    // 概览：近 7 天样例共 492 分钟，比上一时段多 18%。
    expect(find.text('听歌记录'), findsOneWidget);
    expect(find.textContaining('8 小时'), findsWidgets);
    expect(find.text('↑ 18%'), findsOneWidget);

    // 时段是二级选项，概览和排行榜共用。
    await tester.tap(find.text('近 30 天').first);
    await settle(tester);
    expect(find.text('↓ 7%'), findsOneWidget);

    await tester.tap(find.text('排行榜'));
    await settle(tester);
    expect(find.text('近 30 天第一'), findsOneWidget);
    expect(source.calls.last.$1, ListeningRange.month);

    await tester.tap(find.text('艺人'));
    await settle(tester);
    expect(source.calls.last.$2, ListeningRankKind.artists);
    expect(find.text('赵雷'), findsWidgets);

    await tester.tap(find.text('按次数'));
    await settle(tester);
    expect(source.calls.last.$3, ListeningRankOrder.time);
    expect(find.text('按时长'), findsOneWidget);

    // 排行榜页自己的纵向列表。
    final list = find
        .descendant(
          of: find.byKey(const PageStorageKey('history-ranking')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('查看前 100'),
      200,
      scrollable: list,
    );
    await tester.ensureVisible(find.text('查看前 100'));
    await settle(tester);
    await tester.tap(find.text('查看前 100'));
    await settle(tester);
    expect(source.calls.last.$4, 100);
    expect(find.text('收起'), findsOneWidget);

    // 全部历史没有可比的上一时段：不显示名次变化。
    await tester.scrollUntilVisible(find.text('全部'), -300, scrollable: list);
    await tester.tap(find.text('全部'));
    await settle(tester);
    expect(find.text('NEW'), findsNothing);
    expect(find.text('历史第一'), findsNothing);

    // 左滑到最近播放。
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await settle(tester);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('Karma Police'), findsOneWidget);
  });

  testWidgets('首页右上角进入听歌记录', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('听歌记录'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HistoryPage), findsOneWidget);
    expect(find.text('排行榜'), findsOneWidget);
  });
}
