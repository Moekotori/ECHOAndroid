import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'podcast_errors.dart';
import 'podcast_show_page.dart';
import 'podcast_tiles.dart';

/// 发现播客里的一个分类：Apple Podcasts 的分类 ID。
class PodcastCategory {
  const PodcastCategory(this.label, this.genre);

  final String Function(AppLocalizations l10n) label;
  final String genre;
}

/// 发现播客的分类。音乐分类多是歌曲合集，不放进来。
final podcastCategories = [
  PodcastCategory((l) => l.radioNews, '1489'),
  PodcastCategory((l) => l.podcastBusiness, '1321'),
  PodcastCategory((l) => l.podcastTechnology, '1318'),
  PodcastCategory((l) => l.podcastSociety, '1324'),
  PodcastCategory((l) => l.podcastArts, '1301'),
  PodcastCategory((l) => l.podcastComedy, '1303'),
  PodcastCategory((l) => l.podcastHistory, '1487'),
  PodcastCategory((l) => l.podcastEducation, '1304'),
];

/// 播客目录用的地区：简体中文看中国区榜单，繁体看台湾，其它按系统地区，缺省美国。
String podcastRegion(BuildContext context) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'zh') {
    return locale.scriptCode == 'Hant' ? 'tw' : 'cn';
  }
  final device = WidgetsBinding.instance.platformDispatcher.locale.countryCode;
  return (device ?? 'us').toLowerCase();
}

/// 比较订阅地址时忽略协议、大小写和末尾斜杠。
String podcastUrlKey(String url) => url
    .trim()
    .toLowerCase()
    .replaceFirst(RegExp(r'^https?://'), '')
    .replaceFirst(RegExp(r'/+$'), '');

/// 目录节目的订阅状态与动作：读一次我的订阅，认出已订阅的节目；
/// 已订阅时直接进入节目页。目录里点封面不会直接写入订阅，行尾加号仍可一键订阅。
mixin PodcastSubscribing<T extends StatefulWidget> on State<T> {
  BroadcastLibrary get podcastLibrary;

  List<PodcastFeed>? feeds;
  bool feedsFailed = false;
  final _pending = <String>{};
  int _feedGeneration = 0;

  Future<void> loadFeeds() async {
    final generation = ++_feedGeneration;
    try {
      final list = await podcastLibrary.feeds();
      if (mounted && generation == _feedGeneration) {
        setState(() {
          feeds = list;
          feedsFailed = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _feedGeneration) {
        setState(() => feedsFailed = true);
      }
    }
  }

  PodcastFeed? subscribedFeed(PodcastDirectoryShow show) {
    final key = podcastUrlKey(show.feedUrl);
    for (final feed in feeds ?? const <PodcastFeed>[]) {
      if (feed.url.isNotEmpty && podcastUrlKey(feed.url) == key) return feed;
    }
    return null;
  }

  bool subscribing(PodcastDirectoryShow show) => _pending.contains(show.id);

  Future<PodcastFeed?> subscribeShow(PodcastDirectoryShow show) async {
    if (subscribedFeed(show) case final feed?) return feed;
    if (!_pending.add(show.id)) return null;
    setState(() {});
    try {
      final feed = await podcastLibrary.subscribe(show.feedUrl);
      if (mounted) await loadFeeds();
      return feed;
    } catch (error) {
      if (mounted) {
        showEchoToast(
          context,
          podcastSubscribeMessage(context.l10n, error, fromDirectory: true),
        );
      }
      return null;
    } finally {
      _pending.remove(show.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> openFeed(PodcastFeed feed) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PodcastShowPage(library: podcastLibrary, feed: feed),
      ),
    );
    if (mounted) loadFeeds();
  }

  Future<void> openShow(PodcastDirectoryShow show) async {
    if (subscribing(show) || ModalRoute.isCurrentOf(context) == false) return;
    if (subscribedFeed(show) case final existing?) {
      await openFeed(existing);
      return;
    }
    final note = [
      show.author,
      show.genre,
    ].where((s) => s.isNotEmpty).join(' · ');
    final confirmed = await showActionSheet<bool>(
      context,
      title: show.title,
      leading: PodcastCover(url: show.artwork, size: 44),
      note: note.isEmpty ? null : note,
      rows: [(true, Icons.add_rounded, context.l10n.podcastSubscribeOpen)],
    );
    if (confirmed != true ||
        !mounted ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final feed = await subscribeShow(show);
    if (feed != null && mounted && ModalRoute.isCurrentOf(context) != false) {
      await openFeed(feed);
    }
  }
}
