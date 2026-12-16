import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/cloud/cloud_sources_pane.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_cloud_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('saves a cloud drive and queues the opened folder', (
    tester,
  ) async {
    final player = PlayerController();
    addTearDown(player.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: echoTheme(Brightness.light),
        builder: (_, child) => PlayerScope(player: player, child: child!),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudSourcesPane(library: SampleCloudLibrary()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'https://music.test/dav/',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('music.test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('So What'));
    await tester.pump();

    expect(player.track?.title, 'So What');
    expect(player.sampleQueue.map((track) => track.title), [
      'Blue in Green',
      'So What',
      'All Blues',
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    player.toggle();
  });
}
