import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/connect/dsp/pc_dsp_page.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_pc_dsp.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'DSP requires a paired Player and preserves the target on writes',
    () async {
      var writes = 0;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/pair')) {
          return http.Response(
            '{"apiVersion":2,"clientId":"test","accessToken":"test-session"}',
            201,
          );
        }
        if (path.endsWith('/status')) {
          return http.Response(
            jsonEncode({
              'device': {'name': 'PC'},
              'capabilities': {
                if (path.contains('/v2/')) 'dspControl': 1,
                if (path.contains('/v1/')) 'dspControlRequiresPairing': true,
              },
              'playback': {
                'state': 'stopped',
                'positionMs': 0,
                'durationMs': 0,
              },
            }),
            200,
          );
        }
        expect(path, '/echo-link/v2/dsp');
        expect(request.headers['Authorization'], 'Bearer test-session');
        if (request.method == 'GET') {
          return http.Response(jsonEncode(_snapshot), 200);
        }
        expect(request.method, 'PUT');
        expect(jsonDecode(request.body), {
          'target': 'pc:output-a',
          'action': 'bandGain',
          'band': 0,
          'value': -2.5,
        });
        writes++;
        return http.Response('{"error":{"code":"dsp_output_changed"}}', 409);
      });
      final direct = CompanionSession(
        LinkTarget.parse('http://127.0.0.1:26789'),
        client: client,
      );
      final paired = CompanionSession(
        LinkTarget.parse(
          'echo://pair?host=127.0.0.1&port=26789&pairingId=test&secret=fixture',
        ),
        client: client,
      );
      addTearDown(direct.close);
      addTearDown(paired.close);
      expect((await direct.connect()).dspNeedsPairing, isTrue);
      await expectLater(
        direct.readDsp(),
        throwsA(
          isA<LinkException>().having((e) => e.code, 'code', 'dsp_unavailable'),
        ),
      );
      final read = await paired.readDsp();
      expect(read.bands.single.frequencyHz, 1000);
      expect(read.responseDb, [0, 3, 0]);
      await expectLater(
        paired.editDsp(
          read.target,
          const LinkDspChange(LinkDspAction.bandGain, -2.5, band: 0),
        ),
        throwsA(
          isA<LinkException>().having(
            (e) => e.code,
            'code',
            'dsp_output_changed',
          ),
        ),
      );
      expect(writes, 1);
    },
  );

  testWidgets('phone DSP page switches bypass and edits an EQ band', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: echoTheme(Brightness.dark),
        home: const SamplePcDspPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('USB DAC · 96 kHz'), findsOneWidget);
    await tester.tap(find.text('Bypass'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Bypass'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    expect(find.text('Band 06'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Next band'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next band'));
    await tester.pumpAndSettle();
    expect(find.text('Band 07'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous band'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('+2.5 dB'), 200);
    final slider = find.byType(Slider).first;
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getRect(slider).centerLeft + const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(find.text('+2.5 dB'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Effects'));
    await tester.pumpAndSettle();
    expect(find.text('ECHO Studio').hitTestable(), findsOneWidget);
    expect(find.text('Sound effects'), findsOneWidget);
    final compressor = find
        .ancestor(of: find.text('Compressor'), matching: find.byType(Row))
        .at(1);
    final power = find.descendant(
      of: compressor,
      matching: find.byType(EchoSwitch),
    );
    expect(tester.widget<EchoSwitch>(power).value, isFalse);
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(tester.widget<EchoSwitch>(power).value, isTrue);
    await tester.tap(find.text('Compressor'));
    await tester.pumpAndSettle();
    expect(find.text('Threshold'), findsOneWidget);
  });

  testWidgets(
    'upsampling shows applied rate and selects a mode and FIR filter',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: echoTheme(Brightness.dark),
          home: const SamplePcDspPage(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effects'));
      await tester.pumpAndSettle();
      final src = find.text('PCM upsampling');
      await tester.scrollUntilVisible(src.hitTestable(), 180);
      await tester.pumpAndSettle();
      await tester.tap(src);
      await tester.pumpAndSettle();
      expect(find.text('44.1 kHz → 176.4 kHz'), findsOneWidget);
      final mode = find.text('Upsampling mode');
      await Scrollable.ensureVisible(tester.element(mode), alignment: .45);
      await tester.pumpAndSettle();
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2×'));
      await tester.pumpAndSettle();
      expect(find.text('44.1 kHz → 88.2 kHz'), findsOneWidget);
      final advanced = find.text('Filters and output');
      await Scrollable.ensureVisible(tester.element(advanced), alignment: .45);
      await tester.pumpAndSettle();
      await tester.tap(advanced);
      await tester.pumpAndSettle();
      final firstFilter = find.text('First-stage filter · 1×');
      await Scrollable.ensureVisible(
        tester.element(firstFilter),
        alignment: .45,
      );
      await tester.pumpAndSettle();
      await tester.tap(firstFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ECHO Halfband').hitTestable().last);
      await tester.pumpAndSettle();
      expect(find.text('ECHO Gauss Long'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('exact DSP input validates and a failed write can be checked', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var reads = 0;
    final edits = <LinkDspChange>[];
    final current = LinkDspState.fromJson(_snapshot);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: echoTheme(Brightness.light),
        home: PcDspPage.sample(
          deviceName: 'Windows',
          read: ({abort}) async {
            reads++;
            return current;
          },
          edit: (target, change, {abort}) async {
            edits.add(change);
            throw const LinkException('Connection interrupted');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gain = find.text('+3.0 dB');
    await tester.ensureVisible(gain);
    await tester.pumpAndSettle();
    await tester.tap(gain);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '18');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a value within the range'), findsOneWidget);
    expect(edits, isEmpty);
    await tester.enterText(find.byType(TextField), '−2,5');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(edits.single.action, LinkDspAction.bandGain);
    expect(edits.single.value, -2.5);
    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(edits, hasLength(1));
    expect(find.text('Retry'), findsNothing);
    expect(find.text('+3.0 dB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

const _snapshot = {
  'target': 'pc:output-a',
  'output': {'name': 'DAC', 'route': 'local'},
  'mode': {'bypassed': false},
  'equalizer': {
    'enabled': true,
    'preampDb': -3,
    'bands': [
      {
        'frequencyHz': 1000,
        'gainDb': 3,
        'q': 1,
        'enabled': true,
        'filterType': 'peaking',
      },
    ],
  },
  'responseDb': [0, 3, 0],
  'headroomDb': 0,
  'limiter': {'enabled': true, 'ceilingDb': -1, 'releaseMs': 80},
  'presets': [],
  'scenes': [],
};
