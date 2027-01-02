import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/equalizer/eq_graph.dart';
import 'package:echo_mobile/features/equalizer/equalizer_page.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_rows.dart';
import 'package:echo_mobile/features/settings/theme_mode_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 样例模式下的设置短流程：打开子页面、冲突提示、搜索跳转、外观立即生效。
/// 迷你条的唱片一直在转，所以用固定时长 pump。
/// 推入页面的第一帧在后台布局（用于标题飞行动画），所以先推进一小步再等转场结束。
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  Finder statusIn(String label, String status) => find.descendant(
    of: find.ancestor(
      of: find.text(label),
      matching: find.byType(SettingRowBody),
    ),
    matching: find.text(status),
  );

  Future<void> openSettings(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(const EchoApp(preview: true));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('设置'));
    await settle(tester);
  }

  testWidgets('播放设置里的滑动切歌振动默认关，点按可独立开启', (tester) async {
    await openSettings(tester);
    await tester.tap(find.text('播放'));
    await settle(tester);
    final option = find.text('滑动切歌振动');
    await tester.scrollUntilVisible(
      option,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    final settings = SettingsScope.read(tester.element(option));
    expect(settings.flag('swipeTrackHaptics'), isFalse);
    await tester.tap(option);
    await settle(tester);
    expect(settings.flag('swipeTrackHaptics'), isTrue);
    expect(settings.flag('haptics'), isTrue);
    await tester.tap(option);
    await settle(tester);
    expect(settings.flag('swipeTrackHaptics'), isFalse);
  });

  testWidgets('音频处理首页打开信号路径并保存、切换整套音效', (tester) async {
    await openSettings(tester);
    await tester.tap(find.text('音频处理'));
    await settle(tester);
    final settings = SettingsScope.read(tester.element(find.text('音效方案')));
    settings.setAll({'eqOn': true, 'eqPreamp': -5.0});
    await settle(tester);
    expect(statusIn('均衡器', '已旁路'), findsOneWidget);
    expect(
      find.text('USB DAC · Bit-Perfect · 16 bit / 44.1 kHz'),
      findsOneWidget,
    );

    await tester.tap(find.text('信号路径'));
    await settle(tester);
    expect(find.text('南方姑娘 · 赵雷'), findsOneWidget);
    Navigator.of(tester.element(find.text('南方姑娘 · 赵雷'))).pop();
    await settle(tester);

    await tester.tap(find.text('音效方案'));
    await settle(tester);
    await tester.tap(find.text('保存当前音效'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '桌面耳机');
    await settle(tester);
    await tester.tap(find.text('保存'));
    await settle(tester);
    expect(find.text('桌面耳机'), findsWidgets);
    settings.set('eqPreamp', 0.0);
    await settle(tester);
    await tester.tap(find.text('桌面耳机').last);
    await settle(tester);
    expect(settings.number('eqPreamp'), -5);
    expect(find.text('桌面耳机'), findsOneWidget);

    settings.setAll({'bitPerfect': false, 'pcmUpsampling': 'doubleRate'});
    await settle(tester);
    expect(find.text('USB DAC · 44.1 → 88.2 kHz · 2×'), findsOneWidget);

    final options = PlayerOptionsScope.maybeOf(
      tester.element(find.text('信号路径')),
    )!;
    options.target = options.targets.firstWhere((target) => target.id == 'study');
    await settle(tester);
    expect(find.text('书房 PC · 串流'), findsOneWidget);
  });

  testWidgets('首页显示当前输出，音频处理页里关掉 Bit-Perfect 后冲突提示收起', (tester) async {
    await openSettings(tester);
    expect(find.text('正在输出'), findsOneWidget);
    expect(find.text('USB DAC'), findsWidgets);
    expect(find.text('Bit-Perfect'), findsOneWidget);

    await tester.tap(find.text('声音与输出'));
    await settle(tester);
    // USB 分组在播放行为之后，短屏上需要滚动才会创建这一行。
    await tester.scrollUntilVisible(
      find.text('独占输出'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(find.text('独占输出'), findsOneWidget);
    expect(find.text('均衡器'), findsNothing);
    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);

    await tester.tap(find.text('音频处理'));
    await settle(tester);
    expect(find.text('未生效'), findsNothing);
    await tester.tap(find.text('均衡器'));
    await settle(tester);
    expect(find.text('Bit-Perfect 下音效不生效'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);

    await tester.tap(find.text('Bit-Perfect'));
    await settle(tester);
    await tester.tap(find.text('均衡器'));
    await settle(tester);
    expect(find.text('Bit-Perfect 下音效不生效'), findsNothing);
    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);

    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);
    expect(find.text('独占'), findsOneWidget);
  });

  testWidgets('音频处理页是入口列表，子页面里开启后外面显示状态', (tester) async {
    await openSettings(tester);
    await tester.tap(find.text('音频处理'));
    await settle(tester);
    await tester.tap(find.text('Bit-Perfect'));
    await settle(tester);
    expect(statusIn('均衡器', '关闭'), findsOneWidget);
    expect(statusIn('耳机校正', '关闭'), findsOneWidget);
    expect(find.text('居中'), findsOneWidget);

    await tester.tap(find.text('均衡器'));
    await settle(tester);
    final settings = SettingsScope.read(
      tester.element(find.byType(EqualizerPage)),
    );
    await tester.tap(find.byType(EchoSwitch));
    await settle(tester);
    expect(settings.flag('eqOn'), isTrue);
    await tester.tap(find.text('全部预设'));
    await settle(tester);
    // 预设库打开后会把当前项滚进视野，等这段滚动走完再点。
    await settle(tester);
    await tester.tap(find.text('低音增强'));
    await settle(tester);
    expect(settings.number('eq0'), 6);
    expect(settings.text('eqPreset'), '低音增强');
    await tester.tap(find.text('完成'));
    await settle(tester);

    final graph = tester.getRect(find.byType(EqGraph));
    await tester.dragFrom(
      Offset(graph.left + graph.width * .62, graph.center.dy),
      const Offset(0, -60),
    );
    await settle(tester);
    expect(settings.text('eqPreset'), '自定义');
    expect(find.text('+ 存为预设'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);
    expect(find.text('自定义'), findsOneWidget);
    expect(statusIn('耳机校正', '关闭'), findsOneWidget);

    await tester.tap(find.text('声道路由'));
    await settle(tester);
    settings.set('channel.right.gain', -3.0);
    settings.set('balance', -.3);
    await settle(tester);
    expect(find.text('左 30'), findsOneWidget);
    await tester.tap(find.text('恢复居中'));
    await settle(tester);
    expect(settings.number('balance'), 0);
    expect(settings.number('channel.right.gain'), -3.0);
  });

  testWidgets('搜索「均衡器」进入音频处理下的子页面', (tester) async {
    await openSettings(tester);
    await tester.enterText(find.byType(TextField), '均衡');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('音频处理'), findsWidgets);
    await tester.tap(find.text('均衡器').first);
    await settle(tester);
    expect(find.text('前级增益'), findsOneWidget);
  });

  testWidgets('移动端 ECHO Pro 可从设置首页和搜索打开', (tester) async {
    await openSettings(tester);
    final pro = find.text('ECHO Pro');
    await Scrollable.ensureVisible(tester.element(pro), alignment: .5);
    await tester.pump();
    await tester.tap(pro);
    await settle(tester);
    expect(find.textContaining('纯属自愿赞助。不付费也能使用'), findsOneWidget);
    expect(find.textContaining('自行构建'), findsOneWidget);
    expect(find.text('github.com/Moekotori/ECHOAndroid'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('返回'));
    await settle(tester);
    final search = find.byType(TextField);
    await tester.scrollUntilVisible(
      search,
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(search, 'echo pro');
    await settle(tester);
    await tester.tap(pro.first);
    await settle(tester);
    expect(find.text('源代码'), findsOneWidget);
  });

  testWidgets('关于页提供问题反馈入口和礼貌交流提示', (tester) async {
    await openSettings(tester);
    final about = find.text('关于');
    await Scrollable.ensureVisible(tester.element(about), alignment: .5);
    await tester.pump();
    await tester.tap(about);
    await settle(tester);
    expect(find.text('反馈问题'), findsOneWidget);
    expect(
      find.text('github.com/Moekotori/ECHOAndroid/issues'),
      findsOneWidget,
    );
    expect(find.textContaining('大家互不相欠，请文明礼貌地交流'), findsOneWidget);
  });

  testWidgets('搜索「深色」跳到外观，切换深色后整个应用变暗', (tester) async {
    await openSettings(tester);
    await tester.enterText(find.byType(TextField), '深色');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('外观'), findsWidgets);

    // 样例会自动连上 MyGO，设置里多出「互联」一行，外观可能被挤到迷你栏下面。
    await tester.ensureVisible(find.text('外观').first);
    await tester.pump();
    await tester.tap(find.text('外观').first);
    await settle(tester);
    expect(find.text('定时深色'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(ThemeModeView),
        matching: find.text('深色'),
      ),
    );
    await settle(tester);
    final context = tester.element(find.text('定时深色'));
    expect(Theme.of(context).brightness, Brightness.dark);

    await tester.tap(find.text('定时深色'));
    await settle(tester);
    expect(find.text('深色开始'), findsOneWidget);
    expect(find.text('浅色开始'), findsOneWidget);
  });
}
