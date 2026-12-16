import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/artist_info/artist_about.dart';
import 'package:echo_mobile/features/artist_info/artist_info.dart';
import 'package:echo_mobile/features/artist_info/artist_info_client.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _info = ArtistInfo(
  name: 'Aimer',
  biography: 'Aimer is a Japanese singer.',
  portrait: (
    image: Uri.https('upload.wikimedia.org', '/a.jpg'),
    credit: Uri.https('ja.wikipedia.org', '/wiki/File:a.jpg'),
  ),
);

class _Client extends ArtistInfoClient {
  @override
  ({bool hit, ArtistInfo? info}) cached(
    String name,
    String locale, {
    List<String> albums = const [],
  }) => (hit: true, info: _info);
}

/// 第一次查询网络失败，之后成功。
class _FlakyClient extends ArtistInfoClient {
  var calls = 0;

  @override
  ({bool hit, ArtistInfo? info}) cached(
    String name,
    String locale, {
    List<String> albums = const [],
  }) => (hit: false, info: null);

  @override
  Future<ArtistInfo?> lookup(
    String name, {
    required String locale,
    List<String> albums = const [],
  }) async {
    if (calls++ == 0) throw Exception('tunnel 503');
    return _info;
  }
}

void main() {
  testWidgets('查询失败后留在页面上会自动重查', (tester) async {
    final client = _FlakyClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: ArtistAbout(name: 'Aimer', client: client)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Japanese singer'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(client.calls, 2);
    expect(find.textContaining('Japanese singer'), findsOneWidget);
  });

  testWidgets('推入页面时简介和照片等转场结束后才出现', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => Scaffold(
                  body: ArtistAbout(
                    name: 'Aimer',
                    client: _Client(),
                    heading: (_, portrait) =>
                        Text(portrait == null ? 'cover' : 'photo'),
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('cover'), findsOneWidget);
    expect(find.textContaining('Japanese singer'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.text('photo'), findsOneWidget);
    expect(find.textContaining('Japanese singer'), findsOneWidget);
  });
}
