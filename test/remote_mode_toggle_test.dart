import 'package:echo_mobile/design/glass.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/connect/remote_mode_toggle.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<RemoteController> pumpToggle(WidgetTester tester) async {
    final remote = RemoteController();
    addTearDown(remote.dispose);
    remote.open(SampleRemote(), sample: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: echoTheme(Brightness.light),
        home: ListenableBuilder(
          listenable: remote,
          builder: (_, _) => ConnectedDevice(
            name: 'MyGO',
            sample: true,
            remoteMode: remote.remoteMode,
            controller: remote,
            child: const Scaffold(
              body: ToastHost(
                bottom: 120,
                child: Center(child: RemoteModeToggle()),
              ),
            ),
          ),
        ),
      ),
    );
    return remote;
  }

  /// 底部提示每帧的垂直位置；用来检查动画连续、没有跳变。
  double? toastTop(WidgetTester tester) {
    final f = find.byType(GlassSurface);
    return f.evaluate().isEmpty ? null : tester.getRect(f.first).top;
  }

  testWidgets('点开关：旋钮弹过去，提示升起后自己收起，全程逐帧连续', (tester) async {
    final remote = await pumpToggle(tester);
    await tester.tap(find.byType(RemoteModeToggle));
    expect(remote.remoteMode, isTrue);

    final tops = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final top = toastTop(tester);
      if (top != null) tops.add(top);
    }
    expect(find.text('正在遥控 MyGO'), findsOneWidget);
    expect(find.text('电脑播放'), findsOneWidget);
    // 每帧位移都小于 6 px：没有瞬移。
    for (var i = 1; i < tops.length; i++) {
      expect((tops[i] - tops[i - 1]).abs(), lessThan(6), reason: '第 $i 帧');
    }

    // 连续切换：卡片原地换内容，不叠两层毛玻璃。
    await tester.tap(find.byType(RemoteModeToggle));
    expect(remote.remoteMode, isFalse);
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(find.byType(GlassSurface), findsOneWidget);
    expect(find.text('在手机上播放'), findsOneWidget);
    expect(find.text('手机播放'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSurface), findsNothing, reason: '收起后不再绘制');
  });

  testWidgets('拖过半程松手就切换', (tester) async {
    final remote = await pumpToggle(tester);
    await tester.drag(find.byType(RemoteModeToggle), const Offset(14, 0));
    await tester.pumpAndSettle();
    expect(remote.remoteMode, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  for (final action in ['系统取消', '第二指介入', '重新连接同名电脑']) {
    testWidgets('曲库遥控开关拖动遇到$action，保持当前输出且不提示成功', (tester) async {
      final remote = await pumpToggle(tester);
      final toggle = find.byType(RemoteModeToggle);
      final at = tester.getCenter(toggle);
      final first = await tester.startGesture(at);
      await first.moveBy(const Offset(23, 0));
      await first.moveBy(const Offset(15, 0));
      await tester.pump();
      if (action == '系统取消') {
        await first.cancel();
      } else {
        if (action == '第二指介入') {
          final second = await tester.startGesture(at);
          await second.up();
        } else {
          remote.open(SampleRemote(), sample: true);
          await tester.pump();
        }
        await first.moveBy(const Offset(18, 0));
        await first.up();
      }
      await tester.pumpAndSettle();
      expect(remote.remoteMode, isFalse);
      expect(find.text('正在遥控 MyGO'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(remote.remoteMode, isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  }
}
