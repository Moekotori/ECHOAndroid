import 'dart:ui' show SemanticsAction;

import 'package:echo_mobile/features/lyrics/lyric_text.dart';
import 'package:echo_mobile/features/lyrics/lyrics_style.dart';
import 'package:echo_mobile/features/lyrics/lyrics_surface.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the custom lyric glyphs still expose the full line', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final sweep = ValueNotifier<double>(2);
    addTearDown(sweep.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricText(
            LyricLineState(
              text: 'Hello harmony',
              index: 0,
              offset: 0,
              fontSize: 20,
              sweep: sweep,
              surface: const LyricsSurface(
                ink: Colors.white,
                dim: Colors.grey,
                accent: Colors.blue,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Hello harmony'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets(
    'playback progress exposes forward and backward accessibility actions',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final track = SampleLibrary().local.first;
      final player = PlayerController(sampleLibrary: [track]);
      addTearDown(player.dispose);
      player.play(track);
      if (player.playing) player.toggle();
      player.seek(const Duration(seconds: 20));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SeekLine(player: player, color: Colors.blue),
          ),
        ),
      );
      final slider = tester.getSemantics(
        find.bySemanticsLabel('Playback progress'),
      );
      final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
      owner.performAction(slider.id, SemanticsAction.increase);
      await tester.pump();
      expect(player.position, const Duration(seconds: 30));
      owner.performAction(slider.id, SemanticsAction.decrease);
      await tester.pump();
      expect(player.position, const Duration(seconds: 20));
      semantics.dispose();
    },
  );
}
