import 'package:echo_mobile/features/library/library_repair_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'folder relink waits for confirmation, then commits the preview token',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('app.echo.platform/library');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'inspectFiles' => [
            {
              'id': 'a',
              'title': 'Lost track',
              'artist': 'Band',
              'path': 'Music/Old/',
            },
          ],
          'previewFolderRepair' => {
            'token': 'reviewed',
            'newFolder': 'New',
            'matched': 4,
            'missing': 2,
            'samples': ['Disc 1/track.flac'],
          },
          'applyFolderRepair' => 4,
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationDelegates,
          home: LibraryRepairPage(library: LocalMusicLibrary.device!),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lost track'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Relink a folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Music/Old'));
      await tester.pumpAndSettle();
      expect(find.text('Disc 1/track.flac'), findsOneWidget);
      expect(
        calls.where((call) => call.method == 'applyFolderRepair'),
        isEmpty,
      );
      expect(
        calls
            .singleWhere((call) => call.method == 'previewFolderRepair')
            .arguments['oldFolder'],
        'Music/Old',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        calls
            .singleWhere((call) => call.method == 'applyFolderRepair')
            .arguments['token'],
        'reviewed',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
