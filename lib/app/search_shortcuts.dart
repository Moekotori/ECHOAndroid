import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../features/broadcast/broadcast_screens.dart';
import '../features/history/history_page.dart';
import '../features/listening/listening_page.dart';
import '../features/player/player_options.dart';
import '../features/player/sleep_timer_sheet.dart';
import '../features/search/search_shortcut.dart';
import '../l10n/localization.dart';

/// 全局搜索里「功能」一组的入口。页面推在搜索页之上；切标签的先关掉搜索页。
/// 同义词涵盖常用的中、英、日语搜索写法。
List<SearchShortcut> appSearchShortcuts(
  AppLocalizations l10n, {
  required PlayerOptions Function() playerOptions,
  required ValueChanged<int> selectTab,
  BroadcastLibrary? broadcasts,
  ListeningRooms? listening,
  ListeningHistorySource? history,
}) {
  void push(BuildContext context, WidgetBuilder page) =>
      Navigator.of(context).push(CupertinoPageRoute<void>(builder: page));
  void tab(BuildContext context, int index) {
    Navigator.of(context).pop();
    selectTab(index);
  }

  return [
    if (broadcasts != null) ...[
      SearchShortcut(
        label: l10n.radio,
        icon: Icons.sensors_rounded,
        keywords: const ['radio', 'fm', '电台', '電台', '广播', '廣播', '放送', 'ラジオ局'],
        onOpen: (c) => push(c, (_) => RadioScreen(library: broadcasts)),
      ),
      SearchShortcut(
        label: l10n.podcasts,
        icon: Icons.podcasts_rounded,
        keywords: const ['podcast', '播客', '番組'],
        onOpen: (c) => push(c, (_) => PodcastScreen(library: broadcasts)),
      ),
    ],
    if (listening != null)
      SearchShortcut(
        label: l10n.listenTitle,
        icon: Icons.headphones_rounded,
        keywords: const [
          'listen together',
          'party',
          '一起听',
          '一起聽',
          '房间',
          '房間',
          'ルーム',
          'みんなで聴く',
        ],
        onOpen: (c) => push(c, (_) => ListeningPage(service: listening)),
      ),
    if (history != null)
      SearchShortcut(
        label: l10n.listeningHistory,
        icon: Icons.history_rounded,
        keywords: const ['history', 'recent', '记录', '紀錄', '最近', '履歴'],
        onOpen: (c) => Navigator.of(c).push(
          CupertinoPageRoute<void>(
            settings: const RouteSettings(name: 'memory/history'),
            builder: (_) => HistoryPage(source: history),
          ),
        ),
      ),
    SearchShortcut(
      label: l10n.sleepTimer,
      icon: Icons.bedtime_outlined,
      keywords: const ['sleep', 'timer', '睡眠', '定时', '定時', 'おやすみタイマー'],
      onOpen: (c) => pickSleepTimer(c, playerOptions()),
    ),
    SearchShortcut(
      label: l10n.library,
      icon: Icons.library_music_outlined,
      keywords: const ['library', '曲库', '曲庫', '本地', '音楽ライブラリ', '楽曲'],
      onOpen: (c) => tab(c, 1),
    ),
    SearchShortcut(
      label: l10n.link,
      icon: Icons.devices_rounded,
      keywords: const [
        'echo link',
        'pc',
        'computer',
        'remote',
        '电脑',
        '電腦',
        '连接',
        '連接',
        '互联',
        '互聯',
        '遥控',
        '遙控',
        'パソコン',
        'リモコン',
        '連携',
      ],
      onOpen: (c) => tab(c, 2),
    ),
    SearchShortcut(
      label: l10n.settings,
      icon: Icons.settings_outlined,
      keywords: const ['settings', 'preferences', '设置', '設定'],
      onOpen: (c) => tab(c, 3),
    ),
  ];
}
