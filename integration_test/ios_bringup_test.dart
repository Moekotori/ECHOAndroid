import 'dart:async';
import 'dart:io';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Read the iOS catalog, queue, player and create the native route picker',
    (tester) async {
      const files = IosAudioFiles();
      const deadline = Duration(seconds: 5);
      expect(await files.supported(), isTrue);
      final broadcasts = BroadcastLibrary.device!;
      expect(await broadcasts.stations(), isA<List<BroadcastStation>>());
      expect(await broadcasts.feeds(), isA<List<PodcastFeed>>());
      final playback = LocalPlayback.device!;
      final (library, state) = await (
        files.states.first.timeout(deadline),
        playback.state.first.timeout(deadline),
      ).wait;
      expect(
        library.keys,
        containsAll(['tracks', 'favorites', 'playlists', 'recent']),
      );
      for (final track in (library['tracks'] as List).cast<Map>()) {
        expect(track['id'], isA<String>());
        expect(track.containsKey('filePath'), isFalse);
      }
      expect(state.position, greaterThanOrEqualTo(Duration.zero));
      final page = await const LocalPlaybackQueue().window(offset: 0, limit: 2);
      expect(page.total, greaterThanOrEqualTo(0));
      if (page.revision == state.queueRevision && state.trackId != null) {
        expect(state.queueIndex, inInclusiveRange(0, page.total - 1));
      }
      const missing = 'echo-test:missing-ios-entry';
      expect(await const LocalCollections().artwork(missing, 96), isNull);
      expect(await const LocalCollections().isFavorite(missing), isFalse);

      final created = Completer<int>();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(
              dimension: 46,
              child: UiKitView(
                viewType: 'app.echo.platform/route-picker',
                creationParams: const {'dark': false},
                creationParamsCodec: const StandardMessageCodec(),
                onPlatformViewCreated: created.complete,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(await created.future.timeout(deadline), isNonNegative);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !Platform.isIOS,
  );
}
