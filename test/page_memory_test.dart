import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/tab_reselect.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/design/remembered_scroll.dart';
import 'package:echo_mobile/features/history/history_page.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('cold start restores a viewed history tab and back clears it', (
    tester,
  ) async {
    final store = MemorySettingsStore();
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<PageMemory> start() async {
      final memory = await PageMemory.load(store);
      await tester.pumpWidget(EchoApp(preview: true, pageMemory: memory));
      await step();
      return memory;
    }

    final memory = await start();
    await tester.tap(find.bySemanticsLabel('听歌记录'));
    await step();
    await tester.tap(find.text('排行榜'));
    await step();
    final ranking = find.byKey(const PageStorageKey('history-ranking'));
    expect(ranking.hitTestable(), findsOneWidget);
    await memory.flush();
    await tester.pumpWidget(const SizedBox());

    final restored = await start();
    expect(find.byType(HistoryPage), findsOneWidget);
    expect(ranking.hitTestable(), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('首页'));
    await step();
    expect(find.byType(HistoryPage), findsNothing);
    await restored.flush();
    expect((await PageMemory.load(store)).read<String>('home/routes'), isNull);
  });

  testWidgets(
    'an offset waits for additional pages and survives scope changes',
    (tester) async {
      final memory = PageMemory();
      memory.setOffset('songs', 460);
      final saved = RememberedScroll();
      addTearDown(saved.dispose);
      var rows = 8;
      var scope = 'songs';
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          home: PageMemoryScope(
            memory: memory,
            child: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                saved.restore(
                  context,
                  scope,
                  loadMore: rows < 24
                      ? () {
                          setState(() => rows += 8);
                        }
                      : null,
                );
                return Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    height: 160,
                    child: ListView.builder(
                      controller: saved.controller,
                      itemCount: rows,
                      itemExtent: 32,
                      itemBuilder: (_, index) => Text('$scope $index'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(saved.controller.offset, 460);
      refresh(() => scope = 'albums');
      await tester.pumpAndSettle();
      expect(saved.controller.offset, 0);
      refresh(() => scope = 'songs');
      await tester.pumpAndSettle();
      expect(saved.controller.offset, 460);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('tab reselect scrolls the active source only', (tester) async {
    final local = ScrollController(initialScrollOffset: 330);
    final computer = ScrollController(initialScrollOffset: 280);
    addTearDown(local.dispose);
    addTearDown(computer.dispose);
    final tab = GlobalKey();
    Widget list(ScrollController controller) => ListView.builder(
      controller: controller,
      itemCount: 50,
      itemExtent: 48,
      itemBuilder: (_, index) => Text('$index'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: IndexedStack(
          key: tab,
          index: 1,
          children: [
            TabReselectBoundary(active: false, child: list(local)),
            TabReselectBoundary(active: true, child: list(computer)),
          ],
        ),
      ),
    );
    reselectTab(tab.currentContext!);
    await tester.pumpAndSettle();
    expect(local.offset, 330);
    expect(computer.offset, 0);
  });

  testWidgets('cold start opens the saved settings child and player subpage', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    final store = MemorySettingsStore({
      'active-tab': 3,
      'settings/routes': '[{"name":"memory/settings","arg":"about"}]',
      'player/open': true,
      'player/page': 1,
    });
    final memory = await PageMemory.load(store);
    await tester.pumpWidget(EchoApp(preview: true, pageMemory: memory));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final player = find.byType(PlayerPage);
    expect(player, findsOneWidget);
    final pages = find.descendant(of: player, matching: find.byType(PageView));
    expect(tester.widget<PageView>(pages).controller!.page, 1);

    Navigator.of(tester.element(player)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(player, findsNothing);
    expect(find.text('关于').hitTestable(), findsWidgets);
    await memory.flush();
    expect((await PageMemory.load(store)).read<bool>('player/open'), isNull);
  });
}
