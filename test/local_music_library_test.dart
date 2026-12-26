import 'package:echo_mobile/features/library/device_track.dart';
import 'package:echo_mobile/features/tag_editor/device_tag_editing.dart';
import 'package:echo_mobile/features/tag_editor/tag_draft.dart';
import 'package:echo_mobile/features/tag_editor/tag_write_plan.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const methods = MethodChannel('app.echo.platform/library');
  const events = EventChannel('app.echo.platform/library/progress');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockStreamHandler(events, null);
  });

  test(
    'album analysis transmits ordered track IDs and results without saving tags',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const files = LocalLibraryFiles();
      final operations = <String>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        operations.add(call.method);
        expect(call.arguments['requestId'], 'album-request');
        if (call.method == 'cancelAlbumReplayGain') return null;
        expect(call.arguments['trackIds'], ['saf:a', 'saf:b']);
        return {
          'albumGain': -6.25,
          'albumPeak': 0.9,
          'tracks': [
            {'id': 'saf:a', 'gain': 3.0, 'peak': 0.5, 'opus': false},
            {'id': 'saf:b', 'gain': -7.0, 'peak': 0.9, 'opus': true},
          ],
        };
      });
      final album = await files.analyzeAlbumReplayGain([
        'saf:a',
        'saf:b',
      ], 'album-request');
      expect(album.gain, -6.25);
      expect(album.peak, 0.9);
      expect(album.tracks['saf:b']?.opus, isTrue);
      expect(replayGainEdits(album: true, db: album.gain, opus: true), {
        LocalTrackTags.replayGainAlbumKey: <String>[],
        LocalTrackTags.opusAlbumGainKey: ['-2880'],
      });
      await files.cancelAlbumReplayGain('album-request');
      expect(operations, ['analyzeAlbumReplayGain', 'cancelAlbumReplayGain']);
    },
  );

  test('MQA catalog tag displays a badge and keeps the original codec', () {
    final data = {
      'id': 'saf:mqa',
      'title': 'Song',
      'artist': 'Artist',
      'durationMs': 1000,
      'clipStartMs': 0,
      'clipEndMs': 0,
      'fileName': 'song.flac',
      'mimeType': 'audio/flac',
    };
    final tagged = displayDeviceTrack(
      LocalMusicTrack.fromMap({...data, 'mqa': true}),
    );
    expect(tagged.quality.codec, 'FLAC');
    expect(tagged.quality.badge, 'MQA');
    expect(
      displayDeviceTrack(LocalMusicTrack.fromMap(data)).quality.badge,
      'FLAC',
    );
  });

  test('DSD catalog displays the source family and reads channel count', () {
    final dsd = LocalMusicTrack.fromMap({
      'id': 'saf:disc',
      'title': 'Disc',
      'artist': 'Artist',
      'durationMs': 1000,
      'clipStartMs': 0,
      'clipEndMs': 0,
      'mimeType': 'audio/x-wavpack-dsd',
      'fileName': 'disc.wv',
      'sampleRateHz': 22579200,
      'channelCount': 6,
    });
    final track = displayDeviceTrack(dsd);
    expect(track.quality.badge, 'DSD512');
    expect(track.quality.codec, 'DSD');
    expect(track.dsdContainer, 'WavPack DSD');
    expect(track.channelCount, 6);
    const pcm = LocalMusicTrack(
      id: 'saf:pcm',
      title: 'PCM',
      artist: 'Artist',
      duration: Duration.zero,
      fileName: 'disc.wv',
      sampleRateHz: 192000,
    );
    expect(displayDeviceTrack(pcm).quality.badge, 'WV');
    expect(displayDeviceTrack(pcm).dsdContainer, isNull);
  });

  test('track details read indexed tags and file metadata by ID', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(methods, (call) async {
      expect(call.method, 'readTrackDetails');
      expect(call.arguments, {'trackId': 'saf:song'});
      return {
        'id': 'saf:song',
        'title': 'Song',
        'artist': 'Artist',
        'durationMs': 1000,
        'clipStartMs': 0,
        'clipEndMs': 0,
        'albumArtist': 'Various Artists',
        'composer': 'Composer',
        'genre': 'Jazz',
        'fileName': 'song.flac',
        'sizeBytes': 12850000,
      };
    });

    final row = await LocalMusicLibrary.device!.readTrackDetails('saf:song');
    final track = displayDeviceTrack(row!);
    expect(track.albumArtist, 'Various Artists');
    expect(track.composer, 'Composer');
    expect(track.genre, 'Jazz');
    expect(track.fileName, 'song.flac');
    expect(track.sizeBytes, 12850000);
  });

  test(
    'manual ReplayGain reads, changes and clears each gain independently',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final library = LocalMusicLibrary.device!;
      const trackKey = LocalTrackTags.replayGainTrackKey;
      const albumKey = LocalTrackTags.replayGainAlbumKey;
      final patches = <Object?>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        switch (call.method) {
          case 'readTrackTags':
            return {
              'title': 'Song',
              'artist': 'Artist',
              'canEdit': true,
              'extraTags': {
                trackKey: ['-8.00 dB'],
                albumKey: ['+1.25 dB'],
              },
            };
          case 'saveTrackTags':
            patches.add(call.arguments['patch']);
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });
      final values = (await readDeviceTags(library, 'saf:track'))!;
      expect(values[TagField.trackGain], '-8.0');
      expect(values[TagField.albumGain], '1.25');
      final draft = TagDraft(values, target: TagWriteTarget.file);
      addTearDown(draft.dispose);
      draft.set(TagField.trackGain, '-40.01');
      expect(draft.problem(TagField.trackGain), TagProblem.replayGain);
      draft.set(TagField.trackGain, '−5,25 dB');
      expect(draft.canSave, isTrue);
      await saveDeviceTags(library, 'saf:track', draft);
      draft.revert(TagField.trackGain);
      draft.set(TagField.albumGain, '');
      await saveDeviceTags(library, 'saf:track', draft);
      expect(patches, [
        {
          'extraTags': {
            trackKey: ['-5.25 dB'],
          },
        },
        {
          'extraTags': {albumKey: <String>[]},
        },
      ]);
    },
  );

  test(
    'track tag patches retain omitted fields and carry explicit clears',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final library = LocalMusicLibrary.device!;
      messenger.setMockMethodCallHandler(methods, (call) async {
        switch (call.method) {
          case 'readTrackTags':
            if (call.arguments['trackId'] == 'gone') return null;
            expect(call.arguments, {'trackId': 'saf:track'});
            return {
              'title': 'Old title',
              'artist': 'Artist',
              'canEdit': true,
              'trackNumber': 2,
              'lyrics': 'Old lyrics',
              'extraTags': {
                'COMMENT': ['Old remark'],
              },
            };
          case 'saveTrackTags':
            expect(call.arguments, {
              'trackId': 'saf:track',
              'patch': {
                'title': 'New title',
                'trackNumber': 0,
                'lyrics': '',
                'removeArtwork': true,
                'extraTags': {
                  'COMMENT': <String>[],
                  'TRACKTOTAL': ['16'],
                },
              },
            });
            return null;
        }
        throw MissingPluginException(call.method);
      });

      final tags = (await library.readTrackTags('saf:track'))!;
      expect(tags.canEdit, isTrue);
      expect(tags.trackNumber, 2);
      expect(tags.lyrics, 'Old lyrics');
      expect(tags.extraTags['COMMENT'], ['Old remark']);
      expect(await library.readTrackTags('gone'), isNull);
      await library.saveTrackTags(
        'saf:track',
        title: 'New title',
        trackNumber: 0,
        lyrics: '',
        removeArtwork: true,
        extraTags: {
          'COMMENT': [],
          'TRACKTOTAL': ['16'],
        },
      );
    },
  );

  test(
    'lyrics sources, file text and unsaved word timing cross the channel',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final library = LocalMusicLibrary.device!;
      const path = 'lyrics/Song.lrc';
      const text = '[00:01.00]<00:01.00>唱<00:01.50>歌';
      const preview = {
        'format': 'enhancedLrc',
        'synced': true,
        'offsetMs': 0,
        'metadata': <String, String>{},
        'lines': [
          {
            'startMs': 1000,
            'text': '唱歌',
            'background': false,
            'words': [
              {'startMs': 1000, 'endMs': 1500, 'text': '唱'},
            ],
            'alternateTexts': [],
          },
        ],
      };
      messenger.setMockMethodCallHandler(methods, (call) async {
        switch (call.method) {
          case 'readTrackLyrics':
            expect(call.arguments, {'trackId': 'song'});
            return {
              'embeddedReadFailed': false,
              'directoryComplete': true,
              'files': [
                {'path': path, 'role': 'primary'},
              ],
            };
          case 'readLyricsFile':
            expect(call.arguments, {'trackId': 'song', 'path': path});
            return {
              'name': path,
              'text': text,
              'encoding': 'UTF-8',
              'lossy': false,
              'preview': preview,
            };
          case 'previewLyrics':
            expect(call.arguments, {'text': text, 'fileName': path});
            return preview;
          case 'chooseLyricsFile':
            return null;
        }
        throw MissingPluginException(call.method);
      });

      final sources = await library.readTrackLyrics('song');
      expect(sources.files.single.role, LocalLyricsFileRole.primary);
      final document = await library.readLyricsFile(
        'song',
        sources.files.single.path,
      );
      expect(document.text, text);
      expect(document.encoding, 'UTF-8');
      expect(document.preview?.lines.single.words.single.endMs, 1500);
      expect(
        (await library.previewLyrics(text, fileName: path)).synced,
        isTrue,
      );
      expect(await library.chooseLyricsFile(), isNull);
    },
  );

  test(
    'library rescan asks for system audio access only when required',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final library = LocalMusicLibrary.device!;
      final calls = <String>[];
      var permissionNeeded = false;
      var grantPermission = false;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'scanLibrary':
            if (permissionNeeded) {
              throw PlatformException(code: 'audioPermission');
            }
            return {
              'id': 'active-scan',
              'phase': 'preparing',
              'scannedCount': 0,
              'insertedCount': 0,
              'updatedCount': 0,
              'deletedCount': 0,
              'skippedCount': 0,
              'unmatchedCueCount': 0,
            };
          case 'requestAudioAccess':
            if (grantPermission) permissionNeeded = false;
            return grantPermission;
        }
        throw MissingPluginException(call.method);
      });

      expect((await library.scanLibrary())?.id, 'active-scan');
      expect(calls, ['scanLibrary']);

      calls.clear();
      permissionNeeded = true;
      expect(await library.scanLibrary(), isNull);
      expect(calls, ['scanLibrary', 'requestAudioAccess']);

      calls.clear();
      grantPermission = true;
      expect((await library.scanLibrary())?.id, 'active-scan');
      expect(calls, ['scanLibrary', 'requestAudioAccess', 'scanLibrary']);
    },
  );

  test(
    'folder scan, terminal progress and paged CUE metadata cross the channel',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final library = LocalMusicLibrary.device!;
      const folder = <String, Object?>{
        'id': 'primary:Music',
        'name': 'Music',
        'hasAccess': true,
        'lastAttemptFailed': false,
      };
      const scan = <String, Object?>{
        'id': 'scan-1',
        'folderId': 'primary:Music',
        'phase': 'preparing',
        'scannedCount': 0,
        'insertedCount': 0,
        'updatedCount': 0,
        'deletedCount': 0,
        'skippedCount': 0,
        'unmatchedCueCount': 0,
      };
      final partial = {
        ...scan,
        'phase': 'completed',
        'scannedCount': 2,
        'insertedCount': 1,
        'error': 'partialScan',
      };
      messenger.setMockMethodCallHandler(methods, (call) async {
        switch (call.method) {
          case 'chooseFolder':
            return folder;
          case 'startScan':
            expect(call.arguments, {
              'folderId': folder['id'],
              'forceMetadataRead': true,
            });
            return scan;
          case 'latestScan':
            return partial;
          case 'cancelScan':
            expect(call.arguments, {'scanId': 'scan-1'});
            return false;
          case 'tracks':
            expect(call.arguments, {
              'query': 'A_100%',
              'offset': 0,
              'limit': 1,
            });
            return {
              'totalCount': 2,
              'nextOffset': 1,
              'tracks': [
                {
                  'id': 'cue-2',
                  'title': 'A_100%',
                  'artist': 'Artist',
                  'durationMs': 62000,
                  'sampleRateHz': 96000,
                  'clipStartMs': 2000,
                  'clipEndMs': 64000,
                },
              ],
            };
        }
        throw MissingPluginException(call.method);
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            sink.success(scan);
            sink.success(partial);
          },
        ),
      );

      final selected = (await library.chooseFolder())!;
      expect(selected.hasAccess, isTrue);
      final started = await library.startScan(
        folderId: selected.id,
        forceMetadataRead: true,
      );
      expect(started.isScanning, isTrue);
      expect(await library.cancelScan(started.id!), isFalse);
      final progress = await library.scanProgress.take(2).toList();
      expect(progress.map((state) => state.phase), [
        LocalScanPhase.preparing,
        LocalScanPhase.completed,
      ]);
      final finished = await library.latestScan();
      expect(finished.id, started.id);
      expect(finished.isFinished, isTrue);
      expect(finished.errorCode, 'partialScan');

      final page = await library.tracks(query: 'A_100%', limit: 1);
      expect(page.nextOffset, 1);
      expect(page.totalCount, 2);
      expect(page.tracks.single.id, 'cue-2');
      expect(page.tracks.single.clipStart, const Duration(seconds: 2));
      expect(page.tracks.single.clipEnd, const Duration(seconds: 64));
    },
  );
}
