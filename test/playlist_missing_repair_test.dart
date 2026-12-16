import 'package:echo_mobile/features/library/library_repair_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'removing a missing song only sends the selected playlist and track after confirmation',
    (tester) async {
      const channel = MethodChannel('app.echo.platform/library');
      final messenger = tester.binding.defaultBinaryMessenger;
      var removed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'inspectFiles') {
          expect(call.arguments, {'playlistId': 'local:one'});
          return removed
              ? []
              : [
                  {
                    'id': 'expired',
                    'title': 'Missing song',
                    'artist': 'Artist',
                    'path': 'Music/Lost',
                  },
                ];
        }
        if (call.method == 'removeMissingPlaylistTrack') {
          expect(call.arguments, {'playlistId': 'local:one', 'id': 'expired'});
          removed = true;
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LibraryRepairPage(
            library: LocalMusicLibrary.device!,
            playlistId: 'local:one',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove from playlist'));
      await tester.pumpAndSettle();
      expect(removed, isFalse);
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(removed, isTrue);
      expect(find.text('Missing song'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
