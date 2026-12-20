import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('队列另存之前说明不在本机曲库的项目，保留本机歌曲的重复位置', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const library = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    var picks = 0;
    final writes = <Map>[];
    var ids = ['cloud:test'];
    messenger.setMockMethodCallHandler(library, (call) async {
      switch (call.method) {
        case 'playlistQueueTracks':
          return ids.where((id) => !id.startsWith('cloud:')).toList();
        case 'playlistTargets':
          picks++;
          return [
            {'id': 'p', 'title': 'Road', 'count': 1, 'contains': 1},
          ];
        case 'collection':
          return {'total': 0, 'entries': []};
        case 'isFavorite':
          return false;
        case 'artwork':
          return null;
        case 'collectionChange':
          writes.add(call.arguments as Map);
          return {'added': 3, 'skipped': 0};
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(library, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  chooseDevicePlaylist(context, ids, fromQueue: true),
              child: const Text('save'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('save'));
    await tester.pumpAndSettle();
    expect(picks, 0);
    expect(writes, isEmpty);
    ids = ['A', 'cloud:test', 'B', 'A'];
    for (final cancel in [true, false]) {
      await tester.tap(find.text('save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('加入 3 首本机歌曲'), findsOneWidget);
      expect(find.textContaining('1 首不在本机曲库中'), findsOneWidget);
      await tester.tap(find.text(cancel ? '取消' : '加入歌单').last);
      await tester.pumpAndSettle();
      if (cancel) {
        expect(picks, 0);
      } else {
        await tester.tap(find.text('Road'));
        await tester.pumpAndSettle();
      }
    }
    expect(writes.single, {
      'action': 'saveQueue',
      'id': 'p',
      'trackIds': ['A', 'B', 'A'],
    });
    await tester.pumpWidget(const SizedBox());
  });
}
