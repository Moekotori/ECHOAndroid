import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 样例模式下的播放队列：换过渡方式、换歌时列表原地换态并顺滑跟到当前曲目。
void main() {
  testWidgets('队列里切换过渡方式，换歌时「接下来」跟着当前曲目顺滑挪动', (tester) async {
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    final settings = SettingsController();
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await step();
    await tester.tap(find.byType(MiniPlayer));
    await step();
    final player = PlayerScope.read(tester.element(find.byType(PlayerPage)));
    player.playMode = PlayMode.sequential;
    await tester.tap(find.bySemanticsLabel('播放队列').last);
    await step();

    expect(find.text('接下来'), findsOneWidget);
    expect(find.text('无缝播放'), findsOneWidget);
    await tester.tap(find.text('无缝播放'));
    await step();
    expect(settings.flag('trackFade'), isTrue);
    expect(find.textContaining('淡入淡出'), findsOneWidget);
    await tester.tap(find.textContaining('淡入淡出'));
    await step();
    expect(settings.flag('smartTransition'), isTrue);
    expect(settings.flag('trackFade'), isFalse);
    expect(find.textContaining('智能过渡'), findsOneWidget);

    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    final start = scrollable.position.pixels;
    final label = find.text('接下来');
    final labelTop = tester.getTopLeft(label).dy;
    final nextTitle = player.sampleQueue[player.sampleQueueIndex + 1].title;
    player.next();
    final tops = <double>[];
    final offsets = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      offsets.add(scrollable.position.pixels);
      // 下一首那一行从「接下来」下方挪到当前位置，逐帧移动。
      tops.add(tester.getTopLeft(find.text(nextTitle).last).dy);
    }
    await step();
    expect(find.text('接下来'), findsOneWidget);
    // 列表顺滑跟到下一首：一行的距离，分多帧走完。
    expect(scrollable.position.pixels, closeTo(start + 68, 1));
    for (var i = 1; i < offsets.length; i++) {
      expect(offsets[i] - offsets[i - 1], lessThan(20), reason: 'frame $i');
    }
    // 「接下来」最后停在原来的屏幕位置附近，中途不跳。
    expect(tester.getTopLeft(find.text('接下来')).dy, closeTo(labelTop, 1));
    for (var i = 1; i < tops.length; i++) {
      expect((tops[i] - tops[i - 1]).abs(), lessThan(20), reason: 'frame $i');
    }
  });
}
