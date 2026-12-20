import 'package:echo_mobile/features/library/hidden_tracks_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('隐藏曲目逐首恢复，最后一页清空自动返回，全部恢复需要确认', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final items = List.generate(
      51,
      (i) => {'id': '$i', 'title': 'Track $i', 'artist': 'Artist'},
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'hiddenTracks':
          return items
              .skip((call.arguments as Map)['offset'] as int)
              .take(51)
              .toList();
        case 'restoreHiddenTrack':
          items.removeWhere(
            (item) => item['id'] == (call.arguments as Map)['id'],
          );
          return 1;
        case 'restoreAllHiddenTracks':
          final count = items.length;
          items.clear();
          return count;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const HiddenTracksPage(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('Track 50'), findsOneWidget);
    await tester.tap(find.byTooltip('恢复显示'));
    await tester.pumpAndSettle();
    expect(find.text('Track 0'), findsOneWidget);
    expect(items.length, 50);
    await tester.tap(find.text('全部恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(items.length, 50);
    await tester.tap(find.text('全部恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(items, isEmpty);
    expect(find.text('没有隐藏的歌曲'), findsOneWidget);
  });
}
