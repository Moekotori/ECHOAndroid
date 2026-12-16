import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_catalog.dart';
import '../../settings/settings_controller.dart';
import '../../settings/settings_scaffold.dart';
import '../../settings/settings_section.dart';
import 'jizura_options.dart';
import 'jizura_view.dart';

/// 从「Afterglow」播放页打开设置，盖在播放页之上。根导航上没有设置页那层 Material，这里补一层。
void openJizuraSettings(BuildContext context) => unawaited(
  Navigator.of(context, rootNavigator: true).push(
    CupertinoPageRoute<void>(
      builder: (context) => Material(
        color: EchoColors.of(context).bg,
        child: const JizuraSettingsPage(),
      ),
    ),
  ),
);

/// Afterglow 的设置：顶部用同一个引擎循环演一段样例歌词，改任何一项立即按新设置重排；
/// 点预览换一版。下面是方向、配色、演出范围、减少闪烁和画质。
class JizuraSettingsPage extends StatefulWidget {
  const JizuraSettingsPage({super.key});

  @override
  State<JizuraSettingsPage> createState() => _JizuraSettingsPageState();
}

class _JizuraSettingsPageState extends State<JizuraSettingsPage> {
  JizuraCall? _call;
  var _roll = 0;
  var _visible = true;
  String _sent = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      _call?.call('active', _visible);
    }
    _send();
  }

  void _ready(JizuraCall call) {
    _call = call;
    _sent = '';
    call('active', _visible);
    _send();
    call('clock', {'pos': 0, 'playing': true, 'rate': 1});
  }

  /// 设置或样例变了才重发，宿主页按种子决定要不要换画面。
  void _send() {
    final call = _call;
    if (call == null) return;
    final l10n = context.l10n;
    final load = {
      'key': 'settings-preview',
      'roll': _roll,
      'loop': true,
      'title': l10n.jizuraOpenSettings,
      'artist': 'ECHO',
      'duration': 0,
      'lyrics': l10n.lyricsStyleSample
          .split('\n')
          .map((line) => line.replaceAll('/', '／').replaceAll('*', '＊'))
          .join('\n'),
      'options': JizuraOptions.of(SettingsScope.of(context)),
    };
    final key = jsonEncode(load);
    if (key == _sent) return;
    _sent = key;
    call('load', load);
  }

  void _reroll() {
    _roll++;
    _send();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    // 依赖设置：任何一项变化都会经 didChangeDependencies 重发
    SettingsScope.of(context);
    final page = jizuraSettingPage(l10n);
    return LargeTitleScaffold(
      title: l10n.jizuraOpenSettings,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                Semantics(
                  button: true,
                  label: l10n.jizuraPreviewHint,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _reroll,
                    child: AspectRatio(
                      aspectRatio: 4 / 5,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: ColoredBox(
                          color: const Color(0xFF000000),
                          child: JizuraView(onReady: _ready, onMessage: (_) {}),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l10n.jizuraPreviewHint,
                    style: TextStyle(fontSize: 12, color: c.fg2),
                  ),
                ),
              ],
            ),
          ),
        ),
        for (var i = 0; i < page.sections.length; i++)
          SliverToBoxAdapter(
            child: SettingSectionView(page: page, index: i),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
            child: Text(
              l10n.jizuraCredit,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 18 / 12,
                letterSpacing: .2,
                color: c.fg3,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 设置项本身，用通用的设置行绘制。
SettingPage jizuraSettingPage(AppLocalizations l10n) => SettingPage(
  id: 'jizura',
  title: l10n.jizuraOpenSettings,
  icon: Icons.movie_filter_outlined,
  parent: l10n.lyrics,
  summary: (_, _) => '',
  sections: [
    SettingSection(
      rows: [
        ChoiceSetting(
          JizuraOptions.theme,
          label: l10n.jizuraTheme,
          options: [
            for (final id in JizuraOptions.themes)
              (id, JizuraOptions.themeDetail(l10n, id)),
          ],
        ),
        SegmentSetting(
          JizuraOptions.tone,
          label: l10n.jizuraTone,
          options: JizuraOptions.tones,
        ),
        SegmentSetting(
          JizuraOptions.hud,
          label: l10n.jizuraHud,
          options: JizuraOptions.huds,
        ),
        ToggleSetting(
          JizuraOptions.calm,
          label: l10n.jizuraCalm,
          sub: l10n.jizuraCalmDetail,
        ),
      ],
    ),
    SettingSection(
      title: l10n.jizuraParts,
      rows: [
        ToggleSetting(
          JizuraOptions.extra,
          label: l10n.jizuraExtra,
          sub: l10n.jizuraExtraDetail,
        ),
        ToggleSetting(JizuraOptions.wa, label: l10n.jizuraWa),
        ToggleSetting(
          JizuraOptions.horror,
          label: l10n.jizuraHorror,
          sub: l10n.jizuraHorrorDetail,
        ),
      ],
    ),
    SettingSection(
      footer: l10n.jizuraQualityDetail,
      rows: [
        ToggleSetting(
          JizuraOptions.perSong,
          label: l10n.jizuraPerSong,
          sub: l10n.jizuraPerSongDetail,
        ),
        SegmentSetting(
          JizuraOptions.quality,
          label: l10n.jizuraQuality,
          options: JizuraOptions.qualities,
        ),
      ],
    ),
  ],
);
