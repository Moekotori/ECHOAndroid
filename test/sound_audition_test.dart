import 'dart:typed_data';

import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/playback_dsp_binding.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/sound_audition_sheet.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final headphoneOnly in [false, true]) {
    testWidgets(
      'A/B matches loudness and restores settings (headphone only: $headphoneOnly)',
      (tester) async {
        const methods = MethodChannel('app.echo.platform/playback');
        const spectrum = MethodChannel(
          'app.echo.platform/playback/dsp-spectrum',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          return null;
        });
        final subscriptions = <String>[];
        messenger.setMockMethodCallHandler(spectrum, (call) async {
          subscriptions.add(call.method);
          return null;
        });
        final settings = SettingsController(
          initial: {
            'usbExclusive': false,
            'eqOn': true,
            'headphoneOn': true,
            'headphonePresetId': 'autoeq:test',
            'headphoneStrength': 50.0,
            'headphoneConfiguration':
                '{"preampDb":-6,"bands":[{"type":"peak_dip","frequencyHz":1000,"gainDb":6,"q":1}]}',
          },
        );
        final library = SampleLibrary();
        final player = PlayerController()..play(library.track('l8'));
        final binding = PlaybackDspBinding(settings, LocalPlayback.device!);
        addTearDown(() {
          binding.dispose();
          player.dispose();
          settings.dispose();
          messenger.setMockMethodCallHandler(methods, null);
          messenger.setMockMethodCallHandler(spectrum, null);
        });
        await tester.pumpWidget(
          SettingsScope(
            settings: settings,
            child: PlayerScope(
              player: player,
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: appLocalizationDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => openSoundAudition(
                        context,
                        null,
                        headphoneOnly: headphoneOnly,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final l = await AppLocalizations.delegate.load(const Locale('en'));
        Future<TestGesture> hold(int side) async {
          final gesture = await tester.startGesture(
            tester.getCenter(find.text(l.eqHoldToCompare).at(side)),
          );
          await tester.pump(const Duration(milliseconds: 110));
          await tester.pump(const Duration(milliseconds: 90));
          return gesture;
        }

        Future<void> measure(double outputRms) async {
          for (var i = 0; i < 7; i++) {
            await messenger.handlePlatformMessage(
              spectrum.name,
              const StandardMethodCodec().encodeSuccessEnvelope({
                'maxHz': 20000,
                'before': Float64List.fromList([-32]),
                'after': Float64List.fromList([-32]),
                'clippedSamples': 0,
                'inputRmsDbfs': -24.0,
                'outputRmsDbfs': outputRms,
              }),
              (_) {},
            );
          }
          await tester.pump();
        }

        final interrupted = await hold(0);
        await interrupted.up();
        await tester.pump(const Duration(milliseconds: 80));
        expect(subscriptions, ['listen', 'cancel']);
        subscriptions.clear();

        final a = await hold(0);
        expect(settings.soundAuditionApplied, isTrue);
        expect(
          calls.last.arguments['headphoneConfiguration'],
          contains('"gainDb":3.0'),
        );
        await measure(-20);
        expect(subscriptions, ['listen', 'cancel']);
        await a.up();
        await tester.pump(const Duration(milliseconds: 80));
        expect(settings.soundAudition, isNull);

        final b = await hold(1);
        expect(calls.last.arguments['enabled'], headphoneOnly);
        expect(calls.last.arguments['headphoneProfile'], isNull);
        expect(settings.backupPreferences()['eqOn'], isTrue);
        await measure(-24);
        expect(find.text(l.soundAuditionMatched), findsOneWidget);
        await b.up();
        await tester.pump(const Duration(milliseconds: 80));
        expect(calls.last.arguments['enabled'], isTrue);
        expect(calls.last.arguments['headphoneProfile'], 'autoeq:test');

        final matchedA = await hold(0);
        expect(subscriptions, ['listen', 'cancel', 'listen', 'cancel']);
        expect(calls.last.arguments['loudness']['volumeDb'], closeTo(-4, .01));
        await matchedA.up();
        await tester.pump(const Duration(milliseconds: 80));
        expect(calls.last.arguments['loudness'], isNull);
        expect(settings.soundAudition, isNull);
        expect(settings.number('pcmVolume'), 0);
        expect(settings.number('headphoneStrength'), 50);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
