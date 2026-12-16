import 'dart:async';
import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/features/connect/link_collection_download.dart';
import 'package:echo_mobile/features/library/ios_library_sources.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'iOS groups guest vocals by album artist and relinks the same ID',
    (tester) async {
      final files = _IosFiles();
      addTearDown(files.catalogEvents.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: IosLibrarySources(
              service: files,
              computer: const Text('PC catalog'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      files.catalogEvents.add({
        'tracks': [
          {
            'id': 'first',
            'title': 'Chapter One',
            'album': 'Collection',
            'artist': 'Main Artist',
            'albumArtist': 'Various Artists',
          },
          {
            'id': 'second',
            'title': 'Guest Track',
            'album': 'Collection',
            'artist': 'Guest',
            'albumArtist': 'Various Artists',
            'available': false,
          },
          {
            'id': 'other',
            'title': 'Different Album',
            'album': 'Collection',
            'artist': 'Different Artist',
          },
        ],
        'favorites': ['second'],
      });
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate((widget) => widget is DropdownButton),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Albums').last);
      await tester.pumpAndSettle();
      expect(find.text('Collection'), findsNWidgets(2));
      await tester.tap(find.text('Various Artists'));
      await tester.pumpAndSettle();
      expect(find.text('Chapter One'), findsOneWidget);
      expect(find.text('Guest Track'), findsOneWidget);
      expect(find.text('Different Album'), findsNothing);
      await tester.tap(find.text('Computer'));
      await tester.pumpAndSettle();
      expect(find.text('PC catalog').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Local files'));
      await tester.pumpAndSettle();
      expect(find.text('Guest Track').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Guest Track'));
      await tester.pumpAndSettle();
      expect(files.relinked, ['second']);
    },
  );

  test(
    'playlist download previews unique missing tracks and rejects ambiguous versions',
    () async {
      const channel = MethodChannel('app.echo.platform/library');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments['operation'], 'missingTracks');
        final input = jsonDecode(call.arguments['payload'] as String) as Map;
        expect((input['tracks'] as List).map((row) => row['title']), [
          'Ready',
          'Missing',
          'Version',
        ]);
        return jsonEncode({
          'indices': [1, 2],
        });
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final session = CompanionSession(
        LinkTarget.parse('192.168.1.2'),
        client: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/echo-link/peer/v1/catalog');
          final title = request.url.queryParameters['q'];
          final secondPage = request.url.queryParameters['page'] == '2';
          return http.Response(
            jsonEncode({
              'catalog': {
                'page': secondPage ? 2 : 1,
                'pageSize': 1,
                'total': title == 'Version' ? 2 : 1,
                'entries': [
                  {
                    'id': '$title-$secondPage',
                    'kind': 'song',
                    'title': title,
                    'artist': 'Artist',
                    'durationMs': 30000,
                    'canPlay': true,
                  },
                ],
              },
            }),
            200,
          );
        }),
      );
      addTearDown(session.close);
      final plan = await planCollectionDownload(
        session: session,
        desired: [
          for (final title in ['Ready', 'Missing', 'Missing', 'Version'])
            {'title': title, 'artist': 'Artist', 'durationMs': 30000},
        ],
        cancel: Completer<void>().future,
        isCurrent: () => true,
      );
      expect(plan.tracks.map((entry) => entry.id), ['Missing-false']);
      expect(plan.unresolved, 1);
    },
  );
}

class _IosFiles extends IosAudioFiles {
  final catalogEvents = StreamController<Map<Object?, Object?>>();
  final relinked = <String>[];

  @override
  Future<bool> supported() async => true;

  @override
  Stream<Map<Object?, Object?>> get states => catalogEvents.stream;

  @override
  Future<int?> relinkFile(String id) async {
    relinked.add(id);
    return 1;
  }
}
