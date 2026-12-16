import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const address = String.fromEnvironment('ECHO_TEST_PC');
  const query = String.fromEnvironment('ECHO_TEST_QUERY');

  testWidgets('Windows and Android transfer and save original audio', (
    tester,
  ) async {
    final target = LinkTarget.parse(address);
    final pc = CompanionSession(
      target,
      credentials: const EchoLinkPlatform(),
      songStorage: const EchoSongStorage(),
    );
    addTearDown(pc.close);
    expect((await pc.connect()).authorization, LinkAuthorization.paired);
    final catalog = await pc.catalog.browse(query: query);
    final track = catalog.entries.singleWhere(
      (entry) => entry.kind == 'track' && entry.title == query,
    );

    final downloaded = await pc.transfers.downloadToPhone(track.id);
    expect(downloaded.size, greaterThan(0));
    expect(downloaded.name, endsWith('.flac'));
    debugPrint('ECHO_TRANSFER_DOWNLOADED ${downloaded.name}');

    final receiver = await pc.transfers.open(
      'ECHO Transfer QA',
      receiveReady: true,
    );
    try {
      debugPrint('ECHO_TRANSFER_READY');
      LinkTransferItem? pending;
      final wait = Stopwatch()..start();
      while (pending == null && wait.elapsed < const Duration(seconds: 8)) {
        final rows = await receiver.poll(receiveReady: true);
        pending = rows.where((item) => item.state == 'queued').firstOrNull;
        if (pending == null) {
          await tester.pump(const Duration(milliseconds: 250));
        }
      }
      expect(pending, isNotNull, reason: 'Windows queued its audio file');
      final received = await receiver.receiveToPhone(pending!);
      expect(received.acknowledged, isTrue);
      expect(received.file.size, downloaded.size);
      expect(received.file.handle, isNot(downloaded.handle));
      debugPrint('ECHO_TRANSFER_RECEIVED ${received.file.name}');
    } finally {
      await receiver.end();
    }

    final library = LocalMusicLibrary.device!;
    final permission = Stopwatch()..start();
    while (!await library.hasAudioAccess()) {
      expect(permission.elapsed, lessThan(const Duration(seconds: 8)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await library.startScan();
    final scan = Stopwatch()..start();
    while (!(await library.latestScan()).isFinished) {
      expect(scan.elapsed, lessThan(const Duration(seconds: 12)));
      await tester.pump(const Duration(milliseconds: 250));
    }
    final local = (await library.tracks(query: query)).tracks;
    expect(local.where((song) => song.title == query), isNotEmpty);
    final trackId = local.firstWhere((song) => song.title == query).id;
    debugPrint('ECHO_TRANSFER_DECLINE_READY');
    await expectLater(
      pc.transfers.uploadTrack(trackId).timeout(const Duration(seconds: 12)),
      throwsA(
        isA<LinkException>().having(
          (error) => error.code,
          'code',
          anyOf('song_transfer_declined', isNull),
        ),
      ),
    );
    debugPrint('ECHO_TRANSFER_ACCEPT_READY');
    await pc.transfers
        .uploadTrack(trackId)
        .timeout(const Duration(seconds: 12));
    debugPrint('ECHO_TRANSFER_UPLOADED');
  }, skip: address.isEmpty || query.isEmpty);
}
