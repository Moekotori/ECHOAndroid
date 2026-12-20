import 'dart:async';

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/page_memory.dart';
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
  testWidgets('恢复百强榜只构建可见封面，离屏通知合并，回到列表后可滚到底收起', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1170, 2532);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = _HundredSource();
    addTearDown(source.events.close);
    final memory = PageMemory()
      ..write('history/tab', 1)
      ..write('history/expanded', true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PageMemoryScope(
          memory: memory,
          child: Scaffold(
            body: HistoryPage(source: source, clock: () => _now),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.limits, [100]);
    expect(source.reports, 0);
    expect(find.byType(CoverImage).evaluate().length, inInclusiveRange(1, 24));
    expect(find.text('Track 100'), findsNothing);
    final nav = Navigator.of(tester.element(find.byType(HistoryPage)));
    unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      source.events.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
    }
    expect(source.limits, [100]);
    expect(source.reports, 0);
    nav.pop();
    await tester.pumpAndSettle();
    expect(source.limits, [100, 100]);
    expect(source.reports, 0);
    final list = find
        .descendant(
          of: find.byKey(const PageStorageKey('history-ranking')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(find.text('收起'), 560, scrollable: list);
    await tester.ensureVisible(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('Track 100'), findsOneWidget);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(source.limits, [100, 100, 10]);
    expect(find.text('查看前 100'), findsOneWidget);
    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(source.reports, 1);
    expect(source.limits, hasLength(3));
  });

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

class _HundredSource extends _RecordingSource {
  final events = StreamController<void>.broadcast();
  final limits = <int>[];
  var reports = 0;

  @override
  Stream<void> get changes => events.stream;

  @override
  Future<ListeningReport> report(ListeningRange range) {
    reports++;
    return super.report(range);
  }

  @override
  Future<ListeningRanking> ranking(
    ListeningRange range,
    ListeningRankKind kind, {
    ListeningRankOrder order = ListeningRankOrder.plays,
    int limit = 10,
  }) async {
    limits.add(limit);
    return ListeningRanking(
      compared: true,
      entries: [
        for (var i = 1; i <= limit; i++)
          ListeningRankEntry(
            key: 'sample-$i',
            title: 'Track $i',
            subtitle: 'Artist',
            coverTrackId: 'sample-$i',
            plays: 201 - i,
            listenedMs: 3600000,
            tracks: 1,
          ),
      ],
    );
  }
}
