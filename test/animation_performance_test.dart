import 'dart:ui' show FrameTiming, SemanticsAction;

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/app/frame_profile.dart';
import 'package:echo_mobile/design/motion_transform.dart';
import 'package:echo_mobile/design/pressable.dart';
import 'package:echo_mobile/design/stagger.dart';
import 'package:echo_mobile/design/visual_ticks.dart';
import 'package:echo_mobile/features/connect/hub/hub_widgets.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/headphone/headphone_rows.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_bubble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Probe extends StatefulWidget {
  const _Probe(this.rate, this.record);
  final VisualRate rate;
  final ValueChanged<Duration> record;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with VisualTicks {
  @override
  void initState() {
    super.initState();
    visualRate = widget.rate;
  }

  @override
  void onVisualTick(Duration delta) => widget.record(delta);

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Remote extends RemoteController {
  var reads = 0;
  final seeks = <int>[];
  double fraction = .25;

  @override
  double progress() {
    reads++;
    return fraction;
  }

  @override
  void seek(int position, {String? playbackId}) => seeks.add(position);
}

void main() {
  test('帧耗时按刷新率分组，UI 和 raster 任一超时只计一次', () {
    final reports = <String>[];
    final window = FrameProfileWindow(reports.add);
    FrameTiming frame(int ui, int raster) => FrameTiming(
      vsyncStart: 0,
      buildStart: 0,
      buildFinish: ui,
      rasterStart: ui,
      rasterFinish: ui + raster,
      rasterFinishWallTime: ui + raster,
    );
    window.add([frame(30000, 30000)], 60);
    window.add(List.filled(118, frame(5000, 6000)), 120);
    expect(reports, isEmpty);
    window.add([frame(1000, 9000), frame(10000, 11000)], 120);
    expect(reports.single, contains('over 2/120'));
    expect(reports.single, contains('UI p95 5.00 ms max 10.00 ms'));
    expect(reports.single, contains('raster p95 6.00 ms max 11.00 ms'));
  });

  for (final hz in [60, 90, 120]) {
    testWidgets('$hz Hz 交互帧中慢速订阅每秒 30、15、10、1 次且不追补掉帧', (tester) async {
      final ticks = {for (final r in VisualRate.values) r: <Duration>[]};
      await tester.pumpWidget(
        Stack(
          alignment: Alignment.center,
          children: [for (final r in ticks.keys) _Probe(r, ticks[r]!.add)],
        ),
      );
      final step = Duration(microseconds: (1000000 / hz).ceil());
      for (var i = 0; i < hz; i++) {
        await tester.pump(step);
      }
      expect(ticks[VisualRate.display], hasLength(hz));
      for (final r in VisualRate.values.skip(1)) {
        expect(ticks[r], hasLength(30 ~/ r.steps));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(ticks[VisualRate.motion], hasLength(31));
      expect(
        ticks[VisualRate.display]!.last,
        const Duration(milliseconds: 100),
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  testWidgets('减弱动画与进度混用时不把进度拖慢到每两拍一次', (tester) async {
    var calm = 0, progress = 0;
    await tester.pumpWidget(
      Stack(
        alignment: Alignment.center,
        children: [
          _Probe(VisualRate.calm, (_) => calm++),
          _Probe(VisualRate.progress, (_) => progress++),
        ],
      ),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 8334));
    }
    expect(calm, 15);
    expect(progress, 10);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('单独的秒钟订阅每秒唤醒一次，后台和离屏都停止', (tester) async {
    var ticks = 0;
    Future<void> show(bool on) => tester.pumpWidget(
      TickerMode(
        enabled: on,
        child: _Probe(VisualRate.seconds, (_) => ticks++),
      ),
    );
    await show(true);
    await tester.pump(const Duration(milliseconds: 990));
    expect(ticks, 0);
    await tester.pump(const Duration(milliseconds: 10));
    expect(ticks, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(ticks, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, 2);
    await show(false);
    await tester.pump(const Duration(seconds: 2));
    expect(ticks, 2);
  });

  testWidgets('位移只更新绘制与命中位置，切换来源解绑旧监听', (tester) async {
    final a = ValueNotifier(0.0), b = ValueNotifier(-40.0);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    var taps = 0, layouts = 0;
    const target = ValueKey('target');
    Future<void> show(ValueNotifier<double> v) => tester.pumpWidget(
      Center(
        child: MotionTransform.slideY(
          progress: v,
          child: LayoutBuilder(
            builder: (context, _) {
              layouts++;
              return GestureDetector(
                key: target,
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                child: const SizedBox.square(dimension: 30),
              );
            },
          ),
        ),
      ),
    );
    await show(a);
    final origin = tester.getCenter(find.byKey(target));
    a.value = 50;
    await tester.pump();
    expect(layouts, 1);
    expect(tester.getCenter(find.byKey(target)), origin + const Offset(0, 50));
    await tester.tapAt(origin);
    expect(taps, 0);
    await tester.tap(find.byKey(target));
    expect(taps, 1);
    await show(b);
    a.value = 200;
    await tester.pump();
    expect(tester.getCenter(find.byKey(target)), origin - const Offset(0, 40));
  });

  testWidgets('按压和延迟入场在关闭动效后立即复位且保留点击', (tester) async {
    var taps = 0;
    const key = ValueKey('press');
    Future<void> show(bool reduced) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: StaggerIn(
            order: 6,
            child: Pressable(
              onTap: () => taps++,
              child: const SizedBox(key: key, width: 90, height: 50),
            ),
          ),
        ),
      ),
    );
    await show(false);
    final start = tester.getCenter(find.byKey(key));
    await show(true);
    expect(tester.getCenter(find.byKey(key)), start - const Offset(0, 18));
    await tester.tap(find.byType(GestureDetector));
    await tester.pump(const Duration(milliseconds: 450));
    expect(taps, 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('循环装饰只重绘，停用、离屏、失焦和关闭动效后停表', (tester) async {
    Future<void> show({
      bool on = true,
      bool visible = true,
      bool reduced = false,
    }) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: TickerMode(
            enabled: visible,
            child: Column(
              children: [
                StatusDot(color: Colors.red, pulse: on),
                if (on) ...[
                  const SkeletonRows(count: 3),
                  const ChatTypingDots(color: Colors.black),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    await show();
    final old = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = old);
    var builds = 0;
    debugOnRebuildDirtyWidget = (_, _) => builds++;
    Future<int> paints() async {
      var calls = 0;
      void changed() => calls++;
      final painters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<CustomPainter>()
          .toList();
      for (final p in painters) {
        p.addListener(changed);
      }
      await tester.pump(const Duration(milliseconds: 40));
      for (final p in painters) {
        p.removeListener(changed);
      }
      return calls;
    }

    expect(await paints(), 3);
    expect(builds, 0);
    await show(on: false);
    expect(await paints(), 0);
    await show();
    expect(await paints(), 3);
    await show(visible: false);
    expect(await paints(), 0);
    await show(reduced: true);
    expect(await paints(), 0);
    await show();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final inactive = await paints();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(inactive, 0);
    expect(await paints(), 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('兼容无 playbackId 的 PC，同曲换队列项或时长变化后旧进度不能提交', (tester) async {
    final remote = _Remote();
    addTearDown(remote.dispose);
    Future<void> show(String item, int duration) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 320,
            child: LinkPlaybackProgress(
              remote: remote,
              ink: Colors.blue,
              now: RemotePlayback(
                device: 'PC',
                title: 'same',
                artist: '',
                trackId: 'same',
                currentQueueId: item,
                playing: false,
                positionMs: 30000,
                durationMs: duration,
              ),
            ),
          ),
        ),
      ),
    );
    await show('first', 120000);
    final bar = find.byType(GestureDetector);
    for (final next in [120000, 180000]) {
      final finger = await tester.startGesture(tester.getCenter(bar));
      await finger.moveBy(const Offset(68, 0));
      await tester.pump();
      await show('second', next);
      await finger.moveBy(const Offset(16, 0));
      await finger.up();
      await tester.pump();
      expect(remote.seeks, isEmpty);
    }
    await show('radio', 0);
    await tester.tap(bar);
    expect(remote.seeks, isEmpty);
    await show('third', 120000);
    await tester.tap(bar);
    expect(remote.seeks, [60000]);
    final slider = find.semantics
        .byAction(SemanticsAction.increase)
        .evaluate()
        .single;
    final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
    owner.performAction(slider.id, SemanticsAction.increase);
    owner.performAction(slider.id, SemanticsAction.decrease);
    expect(remote.seeks, [60000, 40000, 20000]);
  });

  testWidgets('互联进度拖动取消后继续走表，离屏不采样，松手只提交一次', (tester) async {
    final remote = _Remote();
    addTearDown(remote.dispose);
    const now = RemotePlayback(
      device: 'PC',
      title: 'test',
      artist: '',
      playing: true,
      positionMs: 30000,
      durationMs: 120000,
      playbackId: 'a',
    );
    Future<void> show(bool visible) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: visible,
          child: Center(
            child: SizedBox(
              width: 320,
              child: LinkPlaybackProgress(
                remote: remote,
                now: now,
                ink: Colors.blue,
              ),
            ),
          ),
        ),
      ),
    );
    await show(true);
    expect(find.text('0:30'), findsOneWidget);
    final bar = find.byType(GestureDetector);
    final drag = await tester.startGesture(tester.getCenter(bar));
    await drag.moveBy(const Offset(50, 0));
    await tester.pump();
    await drag.cancel();
    await tester.pump();
    remote.fraction = .5;
    await tester.pump(const Duration(milliseconds: 120));
    expect(remote.seeks, isEmpty);
    expect(find.text('1:00'), findsOneWidget);
    await tester.tap(bar);
    expect(remote.seeks, [60000]);
    await show(false);
    final reads = remote.reads;
    await tester.pump(const Duration(seconds: 2));
    expect(remote.reads, reads);
    await tester.pumpWidget(const SizedBox());
  });
}
