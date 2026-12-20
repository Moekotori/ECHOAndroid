import 'dart:async';

import 'package:echo_mobile/features/connect/link_collection_download.dart';
import 'package:echo_mobile/features/connect/link_song_actions.dart';
import 'package:echo_mobile/features/library/library_overview_source.dart';
import 'package:echo_mobile/features/library/scan_status.dart';
import 'package:echo_mobile/features/settings/library_overview_card.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Scans implements LocalMusicLibrary {
  final events = StreamController<LocalScanSnapshot>.broadcast(sync: true);
  var latest = const LocalScanSnapshot(phase: LocalScanPhase.idle);
  var hasPermission = true;
  var starts = 0;
  var reads = 0;
  void Function(int attempt)? beforeStart;

  @override
  Stream<LocalScanSnapshot> get scanProgress => events.stream;

  @override
  Future<LocalScanSnapshot> latestScan() async => latest;

  @override
  Future<bool> hasAudioAccess() async => hasPermission;

  @override
  Future<bool> requestAudioAccess() async => false;

  @override
  Future<List<LocalMusicFolder>> folders() async {
    reads++;
    return [];
  }

  @override
  Future<LocalScanSnapshot> startScan({
    String? folderId,
    bool forceMetadataRead = false,
  }) async {
    starts++;
    beforeStart?.call(starts);
    return const LocalScanSnapshot(id: 'new', phase: LocalScanPhase.preparing);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const previous = LocalScanSnapshot(
    id: 'prior',
    phase: LocalScanPhase.completed,
  );
  const next = LocalScanSnapshot(id: 'new', phase: LocalScanPhase.completed);
  late _Scans library;
  setUp(() => library = _Scans());
  tearDown(() => library.events.close());

  test(
    'Single download retries even when the old scan ended before scanBusy',
    () async {
      library.beforeStart = (attempt) {
        if (attempt == 1) {
          expect(library.events.hasListener, isTrue);
          library.events.add(previous);
          library.latest = previous;
          throw PlatformException(code: 'scanBusy');
        }
      };
      await refreshAfterLinkDownload(library);
      expect(library.starts, 2);
      expect(library.events.hasListener, isFalse);
    },
  );

  test('A batch waits for the busy run and then for its own ID only', () async {
    library.latest = const LocalScanSnapshot(
      id: 'prior',
      phase: LocalScanPhase.diffing,
    );
    library.beforeStart = (attempt) {
      if (attempt == 1) throw PlatformException(code: 'scanBusy');
    };
    var finished = false;
    final job = indexCollectionDownloads(library).then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    library.events.add(
      const LocalScanSnapshot(id: 'other', phase: LocalScanPhase.cancelled),
    );
    await Future<void>.delayed(Duration.zero);
    expect(library.starts, 1);
    library.events.add(previous);
    await Future<void>.delayed(Duration.zero);
    expect(library.starts, 2);
    library.events.add(previous);
    expect(finished, isFalse);
    library.events.add(next);
    await job;
    expect(library.events.hasListener, isFalse);
  });

  test(
    'The new run can finish before the method channel returns its ID',
    () async {
      library.beforeStart = (_) => library.events.add(next);
      await indexCollectionDownloads(library);
      expect(library.starts, 1);
      expect(library.events.hasListener, isFalse);
    },
  );

  test('Denied audio access leaves no listener and starts no scan', () async {
    library.hasPermission = false;
    await refreshAfterLinkDownload(library);
    expect(library.starts, 0);
    expect(library.events.hasListener, isFalse);
  });

  testWidgets(
    'MediaStore success survives the next failure without registered folders',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const channel = MethodChannel('app.echo.platform/library');
      final messenger = t.binding.defaultBinaryMessenger;
      var time = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'librarySummary');
        return {'lastMediaScanMs': time, 'tracks': 12};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final source = DeviceLibraryOverview(library);
      addTearDown(source.dispose);
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LibraryOverviewScope(
            source: source,
            child: const Scaffold(body: LibraryOverviewCard()),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Not scanned yet'), findsOneWidget);
      final l = t.element(find.byType(LibraryOverviewCard)).l10n;
      const filtered = LocalScanSnapshot(
        phase: LocalScanPhase.queryingMediaStore,
        stage: 'tracks',
        scannedFiles: 2,
        scannedCount: 3,
        skippedCount: 1,
      );
      expect(scanProgressLabel(l, filtered), '2 files · 2 tracks');
      final reported = LocalScanSnapshot.fromMap({
        'phase': 'writingDatabase',
        'stage': 'playlists',
        'folderIndex': 2,
        'folderCount': 3,
        'folderErrors': {'first': 'storageOffline'},
        'scannedFiles': 1,
        'scannedCount': 2,
        'skippedCount': 0,
        'deletedCount': 0,
        'insertedCount': 2,
        'updatedCount': 0,
        'unmatchedCueCount': 0,
      });
      expect(reported.folderErrors['first'], 'storageOffline');
      expect(
        scanProgressLabel(l, reported),
        'Folder 2/3 · Importing playlists',
      );
      time = 1750000000123;
      library.events.add(next);
      await t.pumpAndSettle();
      expect(find.textContaining('Last scanned'), findsOneWidget);
      library.events.add(
        const LocalScanSnapshot(
          id: 'failed',
          phase: LocalScanPhase.error,
          errorCode: 'scanFailed',
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(l.scanFailed), findsOneWidget);
      expect(library.reads, greaterThanOrEqualTo(3));
      expect((await source.read()).lastScan?.millisecondsSinceEpoch, time);
    },
  );
}
