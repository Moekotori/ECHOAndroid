import 'package:echo_mobile/features/connect/hub/devices_pane.dart';
import 'package:echo_mobile/features/connect/hub/hub_models.dart';
import 'package:echo_mobile/features/connect/hub/hub_sheets.dart';
import 'package:echo_mobile/features/connect/hub/link_established.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_link_directory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // 按手机竖屏量布局。
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  }

  testWidgets('自动连上电脑时设备卡片先播连接动画，再换成正式卡片', (tester) async {
    phone(tester);
    final directory = SampleLinkDirectory();
    final remote = RemoteController()..setForeground(false);
    addTearDown(remote.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: DevicesPane(directory: directory, remote: remote),
          ),
        ),
      ),
    );
    // 样例 0.7 秒发现上次用的电脑，再 0.9 秒连上。
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pump(const Duration(milliseconds: 400));
    expect(directory.connected?.name, 'MyGO');
    expect(find.byType(LinkEstablished), findsOneWidget);

    // 动画加停留约 2.8 秒，播完交给正式卡片。
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 1000));
    // 收尾帧里换成正式卡片，再等交叉淡入走完。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LinkEstablished), findsNothing);
    // 正式卡片右上角的设备菜单。
    expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);

    // 断开再连，动画再播一次。
    directory.disconnect(directory.connected!.id);
    await tester.pump(const Duration(milliseconds: 400));
    final reconnect = directory.connect('study');
    await tester.pump(const Duration(milliseconds: 1000));
    expect(await reconnect, isNotNull);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LinkEstablished), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    directory.dispose();
  });

  testWidgets('手动配对接受地址或链接，连上后在弹层里播动画再收起', (tester) async {
    phone(tester);
    final directory = SampleLinkDirectory();
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    result = await showPairingSheet(context, null, directory),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    // 等样例发现待配对的 STUDIO-WS。
    await tester.pump(const Duration(milliseconds: 1800));
    expect(
      directory.peers.any((p) => p.state == PeerState.discovered),
      isTrue,
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));

    await tester.enterText(
      find.byType(TextField),
      'echo://pair?host=192.168.1.42&port=26789&pairingId=a&secret=b',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(directory.connected?.name, 'STUDIO-WS');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LinkEstablished), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(result, isTrue);
    expect(find.byType(LinkEstablished), findsNothing);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    directory.dispose();
  });
}
