import 'package:echo_mobile/features/library/device_folders_page.dart';
import 'package:echo_mobile/features/library/device_scan_rules.dart';
import 'package:echo_mobile/features/library/directory_playlists_page.dart';
import 'package:echo_mobile/features/library/library_overview_source.dart';
import 'package:echo_mobile/features/settings/library_folder_list.dart';
import 'package:echo_mobile/features/settings/library_overview_card.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_mobile/preview/sample_library_overview.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Library implements LocalMusicLibrary {
  final scans = <String?>[];
  LocalScanSnapshot? last;
  bool force = false;
  List<LocalMusicFolder> registered = [];
  @override
  Stream<LocalScanSnapshot> get scanProgress => const Stream.empty();
  @override
  Future<LocalScanSnapshot> latestScan() async =>
      const LocalScanSnapshot(phase: LocalScanPhase.idle);
  @override
  Future<LocalScanSnapshot?> lastManualScan() async => last;
  @override
  Future<List<LocalMusicFolder>> folders() async => registered;
  @override
  Future<LocalScanSnapshot> startScan({
    String? folderId,
    bool forceMetadataRead = false,
  }) async {
    force = forceMetadataRead;
    scans.add(folderId);
    return const LocalScanSnapshot(phase: LocalScanPhase.preparing);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Upgrade preserves the old watch setting and subsequent Flutter edits',
    () async {
      final store = MemorySettingsStore({'other': 'keep'});
      final first = await SettingsController.load(
        store,
        readLegacyFolderWatch: () async => false,
      );
      expect(first.flag('watchFolders'), isFalse);
      expect((await store.load())['other'], 'keep');
      first.set('watchFolders', true);
      await first.flush();
      first.dispose();
      final second = await SettingsController.load(
        store,
        readLegacyFolderWatch: () async => fail('repeat import'),
      );
      expect(second.flag('watchFolders'), isTrue);
      second.dispose();
    },
  );

  test(
    'An unavailable old watch setting is retried without starting scans',
    () async {
      final store = MemorySettingsStore();
      final first = await SettingsController.load(
        store,
        readLegacyFolderWatch: () async =>
            throw PlatformException(code: 'unavailable'),
      );
      expect(first.flag('watchFolders'), isFalse);
      first.set('theme', '深色');
      await first.flush();
      expect((await store.load()).containsKey('watchFolders'), isFalse);
      first.dispose();
      final second = await SettingsController.load(
        store,
        readLegacyFolderWatch: () async => true,
      );
      expect(second.flag('watchFolders'), isTrue);
      second.dispose();
    },
  );

  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('app.echo.platform/library');
  const settings = LocalImportSettings();
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> show(WidgetTester t, Widget page) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: page,
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('Sample library settings scan only the folder the user picks', (
    t,
  ) async {
    final source = SampleLibraryOverview(SampleLibrary());
    final preferences = SettingsController();
    addTearDown(preferences.dispose);
    await show(
      t,
      SettingsScope(
        settings: preferences,
        child: LibraryOverviewScope(
          source: source,
          child: const Scaffold(body: LibraryFolderList()),
        ),
      ),
    );
    final before = await source.folders();
    final add = find.text('Add folder');
    final choice = find.text('/storage/emulated/0/Podcasts');

    await t.tap(add);
    await t.pumpAndSettle();
    expect(choice, findsOneWidget);
    expect(await source.folders(), before);
    expect((await source.latestScan()).phase, LocalScanPhase.idle);

    Navigator.of(t.element(choice)).pop();
    await t.pumpAndSettle();
    expect(choice, findsNothing);
    expect(await source.folders(), before);
    expect((await source.latestScan()).phase, LocalScanPhase.idle);

    await t.tap(add);
    await t.pumpAndSettle();
    await t.tap(choice);
    await t.pump();
    final added = (await source.folders()).last;
    expect(added.name, 'Podcasts');
    expect((await source.folders()).length, before.length + 1);
    final scan = await source.latestScan();
    expect(scan.isScanning, isTrue);
    expect(scan.folderId, added.id);
    for (var step = 0; step < 21; step++) {
      await t.pump(const Duration(milliseconds: 90));
    }
    expect((await source.latestScan()).phase, LocalScanPhase.completed);
  });

  testWidgets(
    'Cancelling a selected folder never registers or scans it; saving uses its draft rules',
    (t) async {
      final library = _Library();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'selectFolder':
            return {
              'id': 'primary:Music',
              'token': 'selected',
              'rules': const FolderScanRules().toMap(),
            };
          case 'confirmFolder':
            return <String, Object?>{};
          default:
            throw MissingPluginException(call.method);
        }
      });
      await show(t, DeviceFoldersPage(library: library));
      expect(find.textContaining('match cover images by filename'), findsOneWidget);
      await t.tap(find.text('Choose folder'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(calls.map((c) => c.method), ['selectFolder']);
      expect(library.scans, isEmpty);
      await t.tap(find.text('Choose folder'));
      await t.pumpAndSettle();
      await t.tap(find.text('Import iTunes XML playlists'));
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(calls.last.arguments['rules']['importITunes'], false);
      expect(calls.last.arguments['token'], 'selected');
      expect(library.scans, ['primary:Music']);
    },
  );
  testWidgets(
    'Reauthorization requests the saved identity and a rejected pick starts no scan',
    (t) async {
      final library = _Library()
        ..registered = [
          const LocalMusicFolder(
            id: 'primary:Old',
            name: 'Old',
            hasAccess: false,
          ),
        ];
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'wrongFolder');
      });
      await show(t, DeviceFoldersPage(library: library));
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pumpAndSettle();
      final l = AppLocalizations.of(t.element(find.text('Old')))!;
      await t.tap(find.text(l.libraryFolderRestore));
      await t.pumpAndSettle();
      expect(calls.single.arguments, {'expected': 'primary:Old'});
      expect(library.scans, isEmpty);
    },
  );
  testWidgets(
    'Reread file tags bypasses metadata fingerprints for one folder',
    (t) async {
      final library = _Library()
        ..registered = [
          const LocalMusicFolder(
            id: 'primary:Music',
            name: 'Music',
            hasAccess: true,
          ),
        ];
      await show(t, DeviceFoldersPage(library: library));
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pumpAndSettle();
      await t.tap(find.text('Reread file tags'));
      await t.pumpAndSettle();
      expect(library.scans, ['primary:Music']);
      expect(library.force, true);
    },
  );
  for (final undo in [false, true]) {
    testWidgets('All supported files clears exclusions, undo = $undo', (
      t,
    ) async {
      Map? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveScanRules');
        saved = call.arguments['rules'] as Map;
        return null;
      });
      await show(
        t,
        const DeviceScanRulesPage(
          settings: settings,
          initial: ScanRules(
            minDurationMs: 30000,
            minSizeBytes: 102400,
            allowedExtensions: ['wav'],
            blockedExtensions: ['mp3'],
            excludedNameKeywords: ['sample'],
            excludedRelativePaths: ['Music/Demos'],
          ),
        ),
      );
      await t.tap(find.text('Scan presets'));
      await t.pumpAndSettle();
      await t.tap(find.text('All supported files'));
      await t.pumpAndSettle();
      expect(saved, isNull);
      expect(find.text('Keep exclusions'), findsOneWidget);
      if (undo) await t.tap(find.text('Keep exclusions'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(saved?['minDurationMs'], 0);
      expect(saved?['minSizeBytes'], 0);
      expect(saved?['allowedExtensions'], isEmpty);
      expect(saved?['blockedExtensions'], undo ? ['mp3'] : isEmpty);
      expect(saved?['excludedNameKeywords'], undo ? ['sample'] : isEmpty);
      expect(saved?['excludedRelativePaths'], undo ? ['Music/Demos'] : isEmpty);
    });
  }

  testWidgets(
    'Partial multi-folder result retries or reauthorizes only the selected folder',
    (t) async {
      final library = _Library()
        ..registered = const [
          LocalMusicFolder(
            id: 'card',
            name: 'Music',
            hasAccess: true,
            storageAvailable: false,
            location: 'SD card / Music',
          ),
          LocalMusicFolder(
            id: 'internal',
            name: 'Music',
            hasAccess: false,
            location: 'Phone / Music',
          ),
        ]
        ..last = const LocalScanSnapshot(
          id: 'folders',
          phase: LocalScanPhase.completed,
          scannedFiles: 1,
          scannedCount: 2,
          insertedCount: 2,
          folderCount: 3,
          errorCode: 'partialScan',
          folderErrors: {
            'card': 'storageOffline',
            'internal': 'folderPermission',
          },
        );
      String? requested;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'selectFolder');
        requested = call.arguments['expected'] as String;
        return null;
      });
      await show(t, DeviceFoldersPage(library: library));
      expect(find.textContaining('1 file · 2 tracks'), findsOneWidget);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(library.scans, ['card']);
      expect(requested, isNull);
      await t.tap(find.text('Grant access again'));
      await t.pumpAndSettle();
      expect(requested, 'internal');
      expect(library.scans, ['card']);
    },
  );

  testWidgets(
    'Overview can cancel a manual scan without stopping a later run',
    (t) async {
      final source = SampleLibraryOverview(SampleLibrary());
      await show(
        t,
        LibraryOverviewScope(
          source: source,
          child: const Scaffold(body: LibraryOverviewCard()),
        ),
      );
      await source.rescan();
      await t.pump();
      await t.pump();
      final id = (await source.latestScan()).id!;
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text('Scan cancelled'), findsOneWidget);
      await source.rescan();
      expect(await source.cancelScan(id), isFalse);
      await t.pump(const Duration(seconds: 2));
      expect((await source.latestScan()).phase, LocalScanPhase.completed);
    },
  );

  testWidgets(
    'A truncated playlist search can continue even when the first page was empty',
    (t) async {
      var page = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'discoverPlaylists');
        page++;
        return {
          'partial': page == 1,
          'hasMore': page == 1,
          'items': [
            if (page == 2)
              {
                'id': 'next',
                'name': 'Road',
                'matched': 1,
                'total': 1,
                'error': false,
                'alreadyImported': false,
              },
          ],
        };
      });
      await show(t, const DirectoryPlaylistsPage(settings: settings));
      final l = t.element(find.byType(DirectoryPlaylistsPage)).l10n;
      expect(find.text(l.scanListEmpty), findsNothing);
      await t.tap(find.text(l.loadMore));
      await t.pumpAndSettle();
      expect(find.text('Road'), findsOneWidget);
      expect(find.text(l.loadMore), findsNothing);
    },
  );

  testWidgets(
    'A duration change preserves saved exclusions and byte thresholds',
    (t) async {
      Map? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        saved = call.arguments['rules'] as Map;
        return null;
      });
      await show(
        t,
        const DeviceScanRulesPage(
          settings: settings,
          initial: ScanRules(
            minDurationMs: 30000,
            blockedExtensions: ['mp3'],
            excludedRelativePaths: ['Music/Demos'],
            excludedNameKeywords: ['intro'],
            minSizeBytes: 314159,
          ),
        ),
      );
      await t.tap(find.text('30 s'));
      await t.pumpAndSettle();
      await t.tap(find.text('Any').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(saved?['minDurationMs'], 0);
      expect(saved?['minSizeBytes'], 314159);
      expect(saved?['blockedExtensions'], ['mp3']);
      expect(saved?['excludedRelativePaths'], ['Music/Demos']);
    },
  );
  testWidgets(
    'A previous manual scan shows skip reasons even when the scanner is idle',
    (t) async {
      final library = _Library()
        ..last = const LocalScanSnapshot(
          phase: LocalScanPhase.completed,
          skippedCount: 1,
          skipReasons: {'Duration': 1},
          skippedSamples: [
            (reason: 'Duration', name: 'intro.flac', path: 'Music'),
          ],
        );
      await show(t, DeviceFoldersPage(library: library));
      expect(find.text('Scan complete'), findsOneWidget);
      await t.tap(find.text('Skipped files'));
      await t.pumpAndSettle();
      expect(find.text('intro.flac'), findsOneWidget);
    },
  );
  testWidgets(
    'Identical folder names retain their storage paths and scan modes',
    (t) async {
      final library = _Library()
        ..registered = [
          const LocalMusicFolder(
            id: 'one',
            name: 'Live',
            hasAccess: true,
            location: 'Phone / Music/Live',
          ),
          const LocalMusicFolder(
            id: 'two',
            name: 'Live',
            hasAccess: true,
            location: 'SD card (A1B2-C3D4) / Music/Live',
            rules: FolderScanRules(watch: false),
          ),
        ];
      await show(t, DeviceFoldersPage(library: library));
      expect(find.text('Live'), findsNWidgets(2));
      expect(
        find.textContaining('Phone / Music/Live\nAutomatic rescan'),
        findsOneWidget,
      );
      expect(
        find.textContaining('SD card (A1B2-C3D4) / Music/Live\nManual rescan'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'After a card disconnects retry rescans the same folder without opening the picker',
    (t) async {
      final library = _Library()
        ..registered = [
          const LocalMusicFolder(
            id: 'card',
            name: 'Live',
            hasAccess: true,
            location: 'SD card / Live',
            storageAvailable: false,
          ),
        ]
        ..last = const LocalScanSnapshot(
          phase: LocalScanPhase.error,
          folderId: 'card',
          errorCode: 'storageOffline',
        );
      await show(t, DeviceFoldersPage(library: library));
      expect(find.textContaining('Reconnect the storage'), findsOneWidget);
      expect(find.textContaining('Added 0'), findsNothing);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(library.scans, ['card']);
    },
  );

  testWidgets(
    'Filtered results open the saved scanning rules without starting another scan',
    (t) async {
      final library = _Library()
        ..last = const LocalScanSnapshot(
          phase: LocalScanPhase.completed,
          skippedCount: 1,
          skipReasons: {'Duration': 1},
        );
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readScanRules');
        return const ScanRules(minDurationMs: 60000).toMap();
      });
      await show(t, DeviceFoldersPage(library: library));
      await t.tap(find.text('Skipped files'));
      await t.pumpAndSettle();
      await t.tap(find.text('Adjust scan rules'));
      await t.pumpAndSettle();
      expect(find.text('60 s'), findsOneWidget);
      expect(library.scans, isEmpty);
    },
  );
  testWidgets(
    'Discovered playlists require confirmation before replacing an existing playlist',
    (t) async {
      var imports = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'importDiscovered') {
          imports++;
          return null;
        }
        return {
          'partial': false,
          'items': [
            {
              'id': 'one',
              'name': 'Road',
              'alreadyImported': true,
              'error': false,
              'matched': 2,
              'total': 3,
            },
          ],
        };
      });
      await show(t, const DirectoryPlaylistsPage(settings: settings));
      await t.tap(find.text('Update imported playlist'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(imports, 0);
      await t.tap(find.text('Update imported playlist'));
      await t.pumpAndSettle();
      await t.tap(find.text('Update imported playlist').last);
      await t.pumpAndSettle();
      expect(imports, 1);
      expect(find.text('Imported'), findsOneWidget);
    },
  );
}
