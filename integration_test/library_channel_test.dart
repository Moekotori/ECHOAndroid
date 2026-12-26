import 'dart:io';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android 曲库、首页和收藏请求不需要专辑 ID', (tester) async {
    const library = LocalCollections();
    const missing = 'echo-test:missing-library-entry';

    // 用实际插件验证分发。空批次走写入通道，但不改变已有收藏。
    final playlists = await library.page(
      LocalCollectionKind.playlists,
      groupSort: 'name',
    );
    expect(playlists.total, greaterThanOrEqualTo(playlists.entries.length));
    expect(
      (await library.homeFeed()).keys,
      containsAll(['recent', 'added', 'frequent']),
    );
    await library.pinnedPlaylists();
    expect(await library.isFavorite(missing), isFalse);
    expect(await library.artwork(missing, 96), isNull);
    expect(await library.addFavorites(const []), (
      added: 0,
      present: 0,
      skipped: 0,
    ));
    expect(await library.albumTracks(missing), isEmpty);
  }, skip: !Platform.isAndroid);
}
