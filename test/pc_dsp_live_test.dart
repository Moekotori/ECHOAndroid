import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/sheet_frame.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/connect/dsp/pc_dsp_page.dart';
import 'package:echo_mobile/features/connect/hub/device_link_directory.dart';
import 'package:echo_mobile/features/connect/hub/link_device_page.dart';
import 'package:echo_mobile/features/connect/hub/link_directory.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';

/// The isolated, playing PC supplies a short-lived pairing link through a file.
void main() {
  final pairingFile = Platform.environment['ECHO_TEST_DSP_PAIR_FILE'];
  testWidgets(
    'connected PC device page writes upsampling and reflects PC-side edits',
    (tester) async {
      Future<void> finishTransition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> until(bool Function() ready, String step) async {
        final clock = Stopwatch()..start();
        while (!ready() && clock.elapsed < const Duration(seconds: 9)) {
          await tester.pump(const Duration(milliseconds: 35));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
        }
        expect(ready(), isTrue, reason: step);
      }

      Future<void> tapVisible(Finder target) async {
        await until(() => target.evaluate().isNotEmpty, 'Control rendered');
        await Scrollable.ensureVisible(tester.element(target), alignment: .45);
        await finishTransition();
        await tester.tap(target.hitTestable());
      }

      final link = File(pairingFile!).readAsStringSync().trim();
      final credentials = _MemoryCredentials();
      CompanionSession session(LinkTarget target) => CompanionSession(
        target,
        client: HttpOverrides.runWithHttpOverrides(
          () => IOClient(HttpClient()),
          _RealHttp(),
        ),
        credentials: credentials,
      );
      final remote = RemoteController();
      final directory = DeviceLinkDirectory(remote: remote, session: session);
      final result = await tester.runAsync(() => directory.add(link));
      expect(result, LinkAddResult.connected);
      expect(remote.connectedPlayback?.playing, isTrue);
      expect(remote.connectedDevice?.canControlDsp, isTrue);
      final observer = session(
        LinkTarget.saved(remote.companion!.target.origin),
      );
      addTearDown(observer.close);
      addTearDown(remote.dispose);
      addTearDown(directory.dispose);
      await tester.runAsync(() async {
        final initial = await observer.readDsp();
        await observer.editDsp(
          initial.target,
          const LinkDspChange.module('src', 'fir', true),
        );
      });
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: echoTheme(Brightness.dark),
          home: LinkDevicePage(
            peer: directory.peers.single,
            directory: directory,
            remote: remote,
          ),
        ),
      );
      await finishTransition();
      await tapVisible(find.text('PC DSP'));
      await until(
        () => find.byType(PcDspPage).evaluate().isNotEmpty,
        'Live DSP page',
      );
      await until(
        () => find.text('Effects').evaluate().isNotEmpty,
        'PC DSP snapshot',
      );
      await tapVisible(find.text('Effects'));
      await finishTransition();
      final src = find.text('PCM upsampling');
      await tester.scrollUntilVisible(src.hitTestable(), 180);
      await finishTransition();
      await tester.tap(src.hitTestable());
      await finishTransition();

      Future<void> selectMode(String label) async {
        await tapVisible(find.text('Upsampling mode'));
        await finishTransition();
        final sheet = find.byType(SheetFrame);
        expect(sheet, findsOneWidget);
        await tester.tap(
          find.descendant(of: sheet, matching: find.text(label)).hitTestable(),
        );
        await until(
          () =>
              sheet.evaluate().isEmpty &&
              find.text(label).evaluate().isNotEmpty,
          'PC confirmed $label',
        );
      }

      await selectMode('2×');
      final first = (await tester.runAsync(observer.readDsp))!;
      expect(first.pcmSrc?.inputHz, 44100);
      expect(first.pcmSrc?.targetHz, 88200);
      expect(first.pcmSrc?.status, LinkPcmSrcStatus.incompatible);
      expect(first.pcmSrc?.activeHz, isNull);

      await selectMode('4×');
      final second = (await tester.runAsync(observer.readDsp))!;
      expect(second.pcmSrc?.targetHz, 176400);
      expect(find.text('ECHO FIR'), findsOneWidget);

      await tester.runAsync(
        () => observer.editDsp(
          second.target,
          const LinkDspChange.module('src', 'fir', false),
        ),
      );
      await tester.pump(const Duration(seconds: 4));
      await until(
        () => find.text('Standard').evaluate().isNotEmpty,
        'Phone refreshed after PC-side change',
      );
      expect((await tester.runAsync(observer.read))?.playing, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: pairingFile == null,
  );
}

class _RealHttp extends HttpOverrides {}

class _MemoryCredentials implements LinkCredentialStore {
  final _entries = <Uri, LinkCredential>{};

  @override
  Future<LinkCredential?> load(Uri origin) async => _entries[origin];

  @override
  Future<void> save(Uri origin, LinkCredential credential) async {
    _entries[origin] = credential;
  }

  @override
  Future<void> remove(Uri origin) async {
    _entries.remove(origin);
  }
}
