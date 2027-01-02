import 'dart:convert';
import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/ios_playlist_sync_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class LocalCatalog extends IosAudioFiles {
  final changes = <List<String>>[];
  bool relinked = false;
  @override
  Future<void> replaceFavorites({
    required List<String> expectedIds,
    required List<String> trackIds,
  }) async {
    expect(expectedIds, ['a']);
    changes.add(trackIds);
  }

  @override
  Future<Map<Object?, Object?>> catalog() async => {
    'tracks': [
      {'id': 'a', 'title': 'A', 'artist': 'Band', 'durationMs': 60000},
      {
        'id': 'b',
        'title': relinked ? 'Different' : 'B',
        'artist': 'Band',
        'durationMs': 60000,
      },
    ],
    'favorites': ['a'],
    'playlists': [
      {
        'id': '1',
        'name': 'Test list',
        'trackIds': ['a'],
      },
    ],
  };
}

class Active extends RemoteController {
  Active(this.companion);
  @override
  final CompanionSession companion;
  @override
  final LinkDevice connectedDevice = LinkDevice.fromJson(
    {
      'device': {'id': 'pc-a', 'name': 'PC'},
      'capabilities': {'collectionSync': 2},
    },
    LinkRole.player,
    LinkAuthorization.paired,
  );
}

void main() {
  testWidgets('iOS collections and keep-existing response', (t) async {
    var writes = 0;
    var conflict = false;
    final catalog = LocalCatalog();
    final remote = Active(
      CompanionSession(
        LinkTarget.parse('http://127.0.0.1:26789'),
        client: MockClient((req) async {
          Map<String, dynamic> data;
          if (req.url.path.endsWith('/collections')) {
            data = {
              'collections': [
                {
                  'key': 'favorites',
                  'name': 'PC Likes',
                  'favorites': true,
                  'trackCount': 1,
                },
                {
                  'key': 'ios:1',
                  'name': 'Test list',
                  'favorites': false,
                  'trackCount': 1,
                },
              ],
            };
          } else if (req.url.path.endsWith('/state')) {
            final likes = req.url.queryParameters['key'] == 'favorites';
            data = {
              'key': likes ? 'favorites' : 'ios:1',
              'exists': true,
              'revision': 'r1',
              'name': likes ? '' : 'Test list',
              'tracks': [
                if (likes)
                  {'title': 'B', 'artist': 'Band', 'durationMs': 60000}
                else
                  {'title': 'A', 'artist': 'Band', 'durationMs': 60000},
              ],
            };
          } else if (req.url.path.endsWith('/replace')) {
            writes++;
            data = {
              'matched': 1,
              'missing': 0,
              'keptExisting': true,
              if (conflict) 'revision': 'r2',
            };
          } else {
            throw StateError('unexpected mock path');
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode(data)),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    addTearDown(() {
      remote.companion.close();
      remote.dispose();
    });
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: echoTheme(Brightness.light),
        home: ToastHost(
          bottom: 0,
          child: IosPlaylistSyncPage(
            remote: remote,
            session: remote.companion,
            audio: catalog,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Test list'), findsOneWidget);
    expect(find.byIcon(Icons.sync), findsNWidgets(2));

    await t.tap(find.text('Test list'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('From phone to computer'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 350));
    expect(writes, 1);
    expect(find.text('1 matched · 0 skipped'), findsOneWidget);
    expect(find.text('Hidden or unmatched entries were kept.'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.byIcon(Icons.sync).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('From computer to phone'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(catalog.changes, [
      ['b'],
    ]);
    expect(writes, 1);

    conflict = true;
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.byIcon(Icons.sync).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Merge tracks'));
    await t.pumpAndSettle();
    expect(writes, 2);
    expect(catalog.changes, hasLength(1));
    expect(
      find.text(
        'Data changed after the preview. Review it again before applying.',
      ),
      findsOneWidget,
    );

    await t.pump(const Duration(seconds: 3));
    await t.tap(find.byIcon(Icons.sync).first);
    // The review intentionally keeps the progress bar active until a choice is made.
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    catalog.relinked = true;
    await t.tap(find.text('From computer to phone'));
    await t.pumpAndSettle();
    expect(catalog.changes, hasLength(1));
    expect(
      find.text(
        'Data changed after the preview. Review it again before applying.',
      ),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
