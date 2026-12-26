import 'dart:ui' show SemanticsAction;

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/dsp/dsp_controls.dart';
import 'package:echo_mobile/features/connect/hub/cast_outputs.dart';
import 'package:echo_mobile/features/connect/playback_panel.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/listening/listening_page.dart';
import 'package:echo_mobile/features/player/lan_cast_controls.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../tool/listening_preview.dart';

class _Cast extends Fake implements CastOutputs {
  final seeks = <int>[];
  final volumes = <double>[];
  @override
  LanCastSession? active;
  @override
  Track? get nowPlaying => null;
  @override
  void seek(int positionMs) => seeks.add(positionMs);
  @override
  void setVolume(double volume) => volumes.add(volume);
  @override
  void toggle() {}
  @override
  Future<void> stop() async {}
}

LanCastSession _session({
  String device = 'avr',
  String id = 'a',
  int index = 0,
  double? volume = .45,
}) => LanCastSession(
  renderer: LanRenderer(id: device, name: device, kind: 'dlna'),
  trackId: id,
  title: 'Song $id',
  index: index,
  count: 3,
  playing: false,
  positionMs: 10000,
  durationMs: 100000,
  receivedAt: DateTime.now(),
  volume: volume,
);

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: appLocalizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(
    body: Center(child: SizedBox(width: 380, child: child)),
  ),
);

Future<TestGesture> _drag(WidgetTester t, int index) async {
  final rect = t.getRect(find.byType(Slider).at(index));
  final finger = await t.startGesture(rect.center);
  await finger.moveBy(const Offset(34, 0));
  await finger.moveBy(const Offset(38, 0));
  await t.pump();
  return finger;
}

double _value(WidgetTester t, int index) =>
    t.widget<Slider>(find.byType(Slider).at(index)).value;

void main() {
  for (final index in [0, 1]) {
    final label = index == 0 ? '投送进度' : '投送音量';
    for (final action in ['系统取消', '双指', '切换设备']) {
      testWidgets('$label遇到$action时撤销预览，不下发命令，正常拖动只提交一次', (t) async {
        final cast = _Cast();
        Future<void> render(LanCastSession session) {
          cast.active = session;
          return t.pumpWidget(
            _app(LanCastControls(cast: cast, session: session)),
          );
        }

        await render(_session());
        final before = _value(t, index);
        final first = await _drag(t, index);
        expect(_value(t, index), greaterThan(before));
        if (action == '系统取消') {
          await first.cancel();
        } else {
          if (action == '双指') {
            final second = await t.startGesture(
              t.getCenter(find.byType(Slider).at(index)),
            );
            await second.up();
          } else {
            await render(_session(device: 'tv'));
          }
          await first.moveBy(const Offset(18, 0));
          await first.up();
        }
        await t.pump();
        expect(cast.seeks, isEmpty);
        expect(cast.volumes, isEmpty);
        expect(_value(t, index), before);
        await (await _drag(t, index)).up();
        await t.pump();
        expect(index == 0 ? cast.seeks : cast.volumes, hasLength(1));
      });
    }
  }

  testWidgets('投送同一位置换歌，或同一首换到队列下一项，都不沿用旧拖动', (t) async {
    final cast = _Cast();
    Future<void> render(LanCastSession session) {
      cast.active = session;
      return t.pumpWidget(_app(LanCastControls(cast: cast, session: session)));
    }

    await render(_session());
    for (final next in [_session(id: 'b'), _session(id: 'b', index: 1)]) {
      final first = await _drag(t, 0);
      await render(next);
      await first.moveBy(const Offset(18, 0));
      await first.up();
      await t.pump();
      expect(cast.seeks, isEmpty);
      expect(_value(t, 0), 10000);
    }
  });

  testWidgets('DspSlider 取消时不改 PC 参数，读屏增大仍提交一次', (t) async {
    final sent = <double>[];
    await t.pumpWidget(
      _app(
        DspSlider(
          label: 'Gain',
          min: -12,
          max: 12,
          value: 0,
          format: dspDb,
          onCommit: sent.add,
        ),
      ),
    );
    await (await _drag(t, 0)).cancel();
    await t.pump();
    expect(sent, isEmpty);
    expect(_value(t, 0), 0);
    // Material 把调节操作放在滑块节点上，外层是参数名。
    final slider = find.semantics
        .byAction(SemanticsAction.increase)
        .evaluate()
        .single;
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      slider.id,
      SemanticsAction.increase,
    );
    await t.pump();
    expect(sent.single, greaterThan(0));
  });

  testWidgets('播放面板换曲后不能向新曲目提交之前的进度', (t) async {
    final sent = <int>[];
    Future<void> show(String id) => t.pumpWidget(
      _app(
        PlaybackPanel(
          state: RemotePlayback(
            device: 'PC',
            title: id,
            trackId: id,
            artist: '',
            playing: false,
            positionMs: 1000,
            durationMs: 100000,
          ),
          onToggle: () {},
          onSeek: sent.add,
        ),
      ),
    );
    await show('A');
    final first = await _drag(t, 0);
    await show('B');
    await first.moveBy(const Offset(18, 0));
    await first.up();
    await t.pump();
    expect(sent, isEmpty);
    expect(_value(t, 0), 1000);
  });

  testWidgets('一起听歌取消拖动时不修改房间音量', (t) async {
    final service = SampleListeningRooms();
    await t.pumpWidget(_app(ListeningPage(service: service)));
    await t.pumpAndSettle();
    final old = service.volume;
    await t.ensureVisible(find.byType(Slider));
    await (await _drag(t, 0)).cancel();
    await t.pumpAndSettle();
    expect(service.volume, old);
    expect(_value(t, 0), old);
  });
}
