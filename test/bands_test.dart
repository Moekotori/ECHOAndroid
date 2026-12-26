import 'dart:convert';

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/artist_info/artist_info_client.dart';
import 'package:echo_mobile/features/bands/artist_bands.dart';
import 'package:echo_mobile/features/bands/band_browser.dart';
import 'package:echo_mobile/features/bands/band_directory.dart';
import 'package:echo_mobile/features/bands/band_library.dart';
import 'package:echo_mobile/features/bands/band_matches.dart';
import 'package:echo_mobile/features/bands/band_member_icon.dart';
import 'package:echo_mobile/features/bands/band_poster.dart';
import 'package:echo_mobile/features/bands/band_profile.dart';
import 'package:echo_mobile/features/connect/pc_catalog_page.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

Track _song(String id, String artist, [String? owner]) => Track(
  id: id,
  title: id,
  artist: artist,
  albumArtist: owner,
  album: 'First Record',
  duration: const Duration(minutes: 3),
  quality: const AudioQuality.lossless('FLAC'),
  cover: const CoverArt(2),
  indexKey: 'A',
);

class _Facts extends ArtistInfoClient {
  String type = 'Group';
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> musicBrainz(
    String path,
    Map<String, String> parameters,
  ) async {
    calls.add('$path $parameters');
    final artist = {
      'name': 'Small Waves',
      'type': type,
      'id': '62c7344c-8d28-44c0-89ee-cdb65c86482f',
    };
    if (path == 'artist/') {
      return {
        'artists': [artist],
      };
    }
    return {
      ...artist,
      'release-groups': [
        {'title': 'First Record'},
      ],
      'relations': [
        {
          'type': 'member of band',
          'direction': 'backward',
          'artist': {'type': 'Person', 'name': 'Tess'},
        },
      ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BandDirectory directory;
  setUpAll(() async {
    directory = await BandDirectory.load();
    await BandMatches.load();
  });
  List<String> findBands(String query, [String category = '']) => directory
      .search(query: query, category: category, local: false, counts: const {})
      .map((hit) => hit.band.name)
      .toList();

  test('桌面图鉴、分类、组合署名及角色声优使用相同的身份', () {
    expect(
      directory.bands.map((b) => b.id).toSet(),
      hasLength(directory.bands.length),
    );
    expect(directory.bands.length, greaterThanOrEqualTo(1640));
    expect(
      directory.bands.map((b) => b.category).toSet(),
      bandCategories.toSet(),
    );
    expect(findBands('林肯公园'), ['Linkin Park']);
    expect(findBands('阿信 （五月天）'), ['五月天']);
    expect(findBands('Ashin Mayday'), ['五月天']);
    expect(findBands('Yukina Minato'), ['Roselia']);
    final roselia = directory.named('Roselia')!;
    expect(roselia.memberForLabel('Yukina Minato')?.name, '相羽あいな');
    expect(roselia.memberForLabel('BanG Dream!'), isNull);
    expect(findBands('湊友希那（CV：相羽あいな）'), ['Roselia']);
    expect(findBands('湊友希那（CV：青山吉能）'), isEmpty);
    expect(findBands('孤独摇滚'), contains('結束バンド'));
    expect(findBands('林肯公园', '华语乐队'), isEmpty);
    expect(directory.identify('ＫＡＲＡ')?.name, 'KARA');
    expect(directory.identify('Kara'), isNull);
    expect(directory.identify('Riverside'), isNull);
    expect(bandKey('X&G'), isNot(bandKey('XG')));
    expect(bandKey('A+B'), isNot(bandKey('AB')));
    final beatles = directory.named('The Beatles')!;
    final bassist = beatles.members.firstWhere((m) => m.name == 'Chas Newby');
    expect(bassist.touring, isTrue);
    expect(bassist.activeIn(1960), isTrue);
    expect(bassist.activeIn(1961), isFalse);
    expect(directory.named('Pink Floyd')!.sessions.first.credits, isNotEmpty);
  });
  test('乐队曲目按别名合并、同一首只计一次，成员个人作品不混入', () async {
    final matches = BandMatches(MemorySettingsStore());
    final library = BandLibrary(
      directory,
      matches,
      tracks: [
        _song('1', '五月天', 'Mayday'),
        _song('2', 'Mayday'),
        _song('3', '阿信'),
        _song('4', '多人', '五月天'),
        _song('5', 'Other;Roselia'),
        _song('6', 'Kara'),
      ],
    );
    await library.read(() => true);
    expect(library.rows.length, 2);
    final mayday = library.search('阿信', '', true).single.band;
    expect(
      library.rows[mayday]!.tracks.map((t) => t.id),
      unorderedEquals(['1', '2', '4']),
    );
    expect(library.search('', '', true).first.band, mayday);
    expect(library.search('Yukina', '', true).single.band.name, 'Roselia');
    expect(library.search('孤独摇滚', '', true), isEmpty);
  });
  test('手动补充、排除、重启与恢复自动识别，均不需要联网', () async {
    final store = MemorySettingsStore();
    final matches = BandMatches(store);
    expect(matches.online, isFalse);
    expect(matches.eligible(directory, 'Small Waves', 1), isFalse);
    await matches.choose('Small Waves', true);
    await matches.choose('五月天', false);
    final restored = BandMatches(store);
    await restored.restore();
    expect(restored.resolve(directory, 'Mayday'), isNull);
    expect(restored.extras(directory).single.name, 'Small Waves');
    await restored.choose('五月天', null);
    await restored.choose('Small Waves', null);
    expect(restored.resolve(directory, 'Mayday')?.name, '五月天');
    expect(restored.extras(directory), isEmpty);
    await restored.enable(true);
    expect(restored.eligible(directory, 'Riverside', 1), isFalse);
    expect(restored.eligible(directory, 'Kara', 1), isFalse);
    expect(restored.eligible(directory, 'Small Waves', 1), isTrue);
    await restored.record('Small Waves', 1, null);
    expect(restored.eligible(directory, 'Small Waves', 1), isFalse);
    expect(restored.eligible(directory, 'Small Waves', 2), isTrue);
  });
  test('联网识别须有唯一团体和专辑证据，专辑名仅在本地比较，取消后不再请求', () async {
    final api = _Facts();
    Future<Map<String, dynamic>?> check(String album, {bool active = true}) =>
        recognizeBand(api, 'Small Waves', [album], active: () => active);
    expect(await check('First Record', active: false), isNull);
    expect(api.calls, isEmpty);
    expect(await check('Unrelated Record'), isNull);
    expect((await check('FIRST RECORD'))?['members'], [
      {'name': 'Tess', 'former': false},
    ]);
    api.type = 'Person';
    expect(await check('First Record'), isNull);
    expect(api.calls.join().toLowerCase(), isNot(contains('record')));
  });
  testWidgets('窄屏空曲库可进图鉴，滚动后搜索角色再看成员', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    Future<void> show(String query) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CustomScrollView(
              controller: controller,
              slivers: [
                BandBrowser(
                  controller: controller,
                  query: query,
                  tracks: const [],
                  onClear: () {},
                  onOpen: (_) => fail('没有歌曲时应展示资料'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show('');
    await tester.tap(find.text('浏览乐队图鉴'));
    await tester.pumpAndSettle();
    controller.jumpTo(930);
    await tester.pumpAndSettle();
    await show('Yukina');
    expect(controller.offset, 0);
    await tester.tap(find.text('Roselia'));
    await tester.pumpAndSettle();
    expect(find.textContaining('相羽あいな'), findsWidgets);
    expect(find.text('曲库里暂无该乐队的歌曲'), findsOneWidget);
    await tester.tap(find.text('相羽あいな').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Aina Aiba'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('艺人页收起阵容仍可打开全部，返回后保留折叠，切换艺人重新展开', (tester) async {
    Future<void> show(String artist) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListView(children: [ArtistBands(name: artist)]),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show('Roselia');
    expect(find.textContaining('相羽あいな'), findsOneWidget);
    await tester.tap(find.text('乐队阵容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('相羽あいな'), findsNothing);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('相羽あいな'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('相羽あいな'), findsNothing);
    await tester.tap(find.text('乐队阵容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('相羽あいな'), findsOneWidget);
    await tester.tap(find.text('乐队阵容'));
    await tester.pumpAndSettle();
    await show('MyGO!!!!!');
    expect(find.textContaining('羊宮妃那'), findsOneWidget);
  });

  testWidgets('各阵容可独立折叠，选年份可直接看到当年成员', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final group = Band.fromJson({
      'id': 'fold-test',
      'name': 'Sample',
      'category': '其他企划',
      'members': [
        {'name': 'Ari', 'years': '2020–2021'},
        {'name': 'Bo', 'years': '2020', 'former': true},
        {'name': 'Cid', 'years': '2021', 'live': true},
      ],
      'parts': [
        {'role': 'Star', 'actor': 'Ari', 'singer': 'Bo', 'series': 'Story'},
      ],
      'sessions': [
        {
          'album': 'Session',
          'credits': [
            ['Voice', 'Ari'],
          ],
          'source': 'https://example.com',
        },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('open')),
      ),
    );
    openBandProfile(
      tester.element(find.text('open')),
      BandRow(group),
      directory: directory,
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('成员');
    expect(find.text('Ari'), findsNothing);
    expect(find.text('Bo'), findsOneWidget);
    await tap('前成员');
    expect(find.text('Bo'), findsNothing);
    await tap('巡演乐手');
    expect(find.text('Cid'), findsOneWidget);
    await tap('巡演乐手');
    expect(find.text('Cid'), findsNothing);
    await tap('成员');
    expect(find.text('Ari'), findsNothing);
    await tap('历年阵容');
    await tap('2020');
    expect(find.text('Ari'), findsOneWidget);
    expect(find.text('Bo'), findsOneWidget);
    await tap('成员');
    expect(find.text('Ari'), findsNothing);
    expect(find.text('Bo'), findsNothing);
    await tap('2020');
    await tap('2021');
    expect(find.text('Ari'), findsOneWidget);
    expect(find.text('Bo'), findsNothing);
    await tap('角色与配音');
    expect(find.text('Star'), findsNothing);
    expect(find.text('Session'), findsOneWidget);
    await tap('录音阵容');
    expect(find.text('Session'), findsNothing);
    await tap('角色与配音');
    expect(find.text('Star'), findsOneWidget);
    expect(find.text('Session'), findsNothing);
  });

  testWidgets('窄屏下封面和阵容分别打开，前成员搜索优先展示命中成员，返回保留条件', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final source = [_song('1', 'Roselia'), _song('2', 'MyGO!!!!!')];
    final opened = <String>[];
    Future<void> show(String query, {double scale = 1}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: CustomScrollView(
              controller: controller,
              slivers: [
                BandBrowser(
                  controller: controller,
                  query: query,
                  tracks: source,
                  onClear: () {},
                  onOpen: (row) => opened.add(row.band.name),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show('');
    expect(find.byType(BandPoster), findsNWidgets(2));
    final shortcut = find.bySemanticsLabel(RegExp('Roselia · 乐队阵容'));
    expect(tester.getSize(shortcut).height, greaterThanOrEqualTo(48));
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('曲库里暂无该乐队的歌曲'), findsNothing);
    expect(find.textContaining('5 位成员 · 2 位前成员'), findsOneWidget);
    expect(find.text('成员'), findsOneWidget);
    expect(find.text('前成员'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('相羽あいな')).dy,
      lessThan(tester.getTopLeft(find.text('遠藤ゆりか')).dy),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roselia'));
    expect(opened, ['Roselia']);
    await tester.tap(find.byTooltip('全部分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('欧美乐队'));
    await tester.pumpAndSettle();
    expect(find.text('清除筛选'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.byType(BandPoster), findsNWidgets(2));

    await show('明坂聡美', scale: 1.45);
    expect(find.text('明坂聡美'), findsOneWidget);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    final first = tester.widget<BandMemberIcon>(
      find.byType(BandMemberIcon).first,
    );
    expect(first.member.name, '明坂聡美');
    expect(first.highlight, isTrue);
    await tester.tap(find.text('前成员'));
    await tester.pumpAndSettle();
    expect(find.text('明坂聡美'), findsNothing);
    expect(find.text('相羽あいな'), findsOneWidget);
    await tester.tap(find.text('前成员'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BandMemberIcon>(find.byType(BandMemberIcon).first)
          .highlight,
      isTrue,
    );
    expect(directory.named('Roselia')!.members.first.name, '相羽あいな');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('明坂聡美'), findsOneWidget);
    expect(opened, ['Roselia']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本机读取失败仍可查图鉴，重试按索引分批读取并打开匹配的乐队', (tester) async {
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var requests = 0;
    var openCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'collection');
      expect(call.arguments['kind'], 'bands');
      if (++requests == 1) throw PlatformException(code: 'unavailable');
      final groups = call.arguments['bandGroups'] as Map;
      expect(groups.length, lessThanOrEqualTo(256));
      expect(
        groups.values.cast<List>().expand((list) => list).length,
        lessThanOrEqualTo(800),
      );
      final entries = [
        for (final group in groups.entries)
          if ((group.value as List).contains('ロゼリア'))
            {'id': group.key, 'title': 'Roselia', 'subtitle': '', 'count': 7},
      ];
      return {'total': entries.length, 'entries': entries};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomScrollView(
            controller: controller,
            slivers: [
              BandBrowser(
                controller: controller,
                query: 'Yukina',
                onClear: () {},
                onOpen: (row) => openCount = row.count,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法加载本机曲库'), findsOneWidget);
    await tester.tap(find.text('全部图鉴'));
    await tester.pumpAndSettle();
    expect(find.text('Roselia'), findsOneWidget);
    expect(requests, 1);
    await tester.tap(find.text('本机曲库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roselia'));
    await tester.pumpAndSettle();
    expect(openCount, 7);
    expect(requests, greaterThan(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('电脑声明乐队能力后使用设备自己的目录和艺人 ID', (tester) async {
    final calls = <Map<String, String>>[];
    final session = CompanionSession(
      LinkTarget.discovered(
        Uri.parse('http://192.168.1.2:26789'),
        LinkRole.libraryOnly,
      ),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/device')) {
          return http.Response(
            '{"device":{"name":"PC"},"capabilities":{"playbackControl":false,"bandCatalog":true}}',
            200,
          );
        }
        final params = request.url.queryParameters;
        calls.add(params);
        return http.Response(
          jsonEncode({
            'catalog': {
              'page': 1,
              'pageSize': 24,
              'total': 1,
              'entries': [
                params['kind'] == 'bands'
                    ? {
                        'id': 'opaque.artist',
                        'kind': 'artist',
                        'title': 'Roselia',
                        'count': 3,
                      }
                    : {'id': 'track.1', 'kind': 'track', 'title': 'Test Song'},
              ],
            },
          }),
          200,
        );
      }),
    );
    final remote = RemoteController(pcOutputOnly: true)..setForeground(false);
    addTearDown(remote.dispose);
    remote.open(session, sample: false);
    await tester.pump();
    final settings = SettingsController(
      initial: {
        'libraryTabs':
            'bands,tracks,playlists,albums,artists,genres,folders,liked',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScope(
          settings: settings,
          child: PcCatalogPage(remote: remote, session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls.single, {'kind': 'bands', 'page': '1'});
    await tester.tap(find.text('全部图鉴'));
    await tester.pumpAndSettle();
    expect(calls.last['directory'], '1');
    await tester.enterText(find.byType(TextField), 'Yukina');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(calls.last['q'], 'Yukina');
    await tester.tap(find.text('Roselia'));
    await tester.pumpAndSettle();
    expect(calls.last['parentKind'], 'artist');
    expect(calls.last['parentId'], 'opaque.artist');
    expect(find.text('Test Song'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
