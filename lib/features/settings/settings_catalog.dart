import 'library_backup_actions.dart';
import '../../design/toast.dart';
import '../tag_editor/tag_editor_host.dart';
import '../library/library_repair_page.dart';
import '../library/hidden_tracks_page.dart';
import '../library/directory_playlists_page.dart';
import '../library/device_scan_rules.dart';
import '../library/library_overview_source.dart';
import '../library/ios_import_actions.dart';
import '../connect/hub/hub_sheets.dart' show pairManually;
import '../connect/connected_device.dart';
import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../licenses/license_catalog.dart' show echoMobileSourceUrl;
import '../lyrics/jizura/jizura_options.dart';
import '../lyrics/lyrics_appearance.dart';
import '../lyrics/lyrics_font.dart';
import '../lyrics/styles/jizura_style.dart';
import '../lyrics/hyperlane/hyperlane_look.dart';
import '../lyrics/styles/catbot_style.dart';
import '../lyrics/styles/retro_player_lyrics.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import '../plugins/plugin_appearance.dart';
import '../../design/theme_presets.dart';
import 'theme_gallery_page.dart';
import '../plugins/plugin_controller.dart';
import '../lyrics/word_effect.dart';
import '../player/player_controller.dart';
import '../player/playback_transition.dart';
import '../player/signal_path_sheet.dart';
import '../onboarding/onboarding_replay.dart';
import 'advanced_audio_settings.dart';
import 'app_update_host.dart';
import 'equalizer_presets.dart';
import 'keyboard_shortcuts_help.dart';
import 'output_info.dart';
import 'local_audio_capabilities.dart';
import 'usb_device_settings.dart';
import 'usb_diagnostics_sheet.dart';
import 'pcm_upsampling.dart';
import 'mseb_presets.dart';
import 'playback_dsp_settings.dart';
import 'settings_controller.dart';
import 'sound_preset_labels.dart';
import 'sound_schemes_sheet.dart';

const echoDeveloper = 'Moekotori';
const echoSteamUrl = 'https://store.steampowered.com/app/5105090/';
const echoWebsiteUrl = 'https://echonext.moe';
const echoAfdianUrl = 'https://afdian.com/a/echonext';

typedef SettingTest = bool Function(SettingsController s);

/// 一行设置。具体类型决定它画成开关、选项、分段、滑块还是按钮。
sealed class SettingRow {
  const SettingRow({this.label = '', this.sub, this.visible, this.dim});
  final String label;
  final String? sub;

  /// 依赖其他开关时，不满足就收起。
  final SettingTest? visible;

  /// 和其他设置冲突时变淡且不可点。
  final SettingTest? dim;
}

class UpdatePanelSetting extends SettingRow {
  const UpdatePanelSetting({required super.label});
}

class AboutVersionSetting extends SettingRow {
  const AboutVersionSetting({required super.label});
}

class ToggleSetting extends SettingRow {
  const ToggleSetting(
    this.key, {
    required super.label,
    super.sub,
    super.visible,
    super.dim,
  });
  final String key;
}

class ChoiceSetting extends SettingRow {
  const ChoiceSetting(
    this.key, {
    required super.label,
    required this.options,
    this.note,
    this.value,
    this.onSelected,
    this.audition = false,
    this.dimIn,
    super.visible,
    super.dim,
  });
  final String key;
  final String? note;
  final bool audition;
  final String Function(SettingsController)? value;
  final bool Function(BuildContext, SettingsController)? dimIn;
  final void Function(BuildContext, SettingsController, String)? onSelected;

  /// (值, 补充说明)
  final List<(String, String?)> options;
}

class SegmentSetting extends SettingRow {
  const SegmentSetting(
    this.key, {
    super.label,
    required this.options,
    super.visible,
    super.dim,
  });
  final String key;
  final List<String> options;
}

class SliderSetting extends SettingRow {
  const SliderSetting(
    this.key, {
    required super.label,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    this.lyricPreview = false,
    super.visible,
    super.dim,
  });
  final String key;
  final double min, max;
  final int divisions;
  final String Function(double) format;
  final bool lyricPreview;
}

class AppPermissionsSetting extends SettingRow {
  const AppPermissionsSetting() : super(label: '');
}

/// 只读信息，例如「输出设备」和「版本」.
class InfoSetting extends SettingRow {
  const InfoSetting({
    required super.label,
    super.sub,
    super.visible,
    required this.value,
  });
  final String Function(SettingsController s, OutputInfo out) value;
}

/// 右侧带一个小按钮，例如「重新扫描」「导出备份」。
class ActionSetting extends SettingRow {
  const ActionSetting({
    required super.label,
    super.sub,
    required this.button,
    this.message,
    this.apply,
    this.run,
    super.dim,
    super.visible,
  });
  final String button;
  final String? message;
  final Future<void> Function(BuildContext)? run;
  final void Function(SettingsController)? apply;
}

/// 整行可点，右侧是当前值和箭头，例如「音乐目录」「扫描规则」。
/// [value] 异步读取，返回后重读。[detail] 在标题下显示实时摘要。
class OpenSetting extends SettingRow {
  const OpenSetting({
    required super.label,
    super.sub,
    required this.run,
    this.value,
    this.detail,
    this.icon,
  });
  final Future<void> Function(BuildContext) run;
  final Future<String?> Function(BuildContext)? value;
  final String Function(BuildContext)? detail;
  final IconData? icon;
}

/// 曲库总览：曲目数、专辑与艺人、时长、空间、格式构成，以及上次扫描和「重新扫描」。
class LibraryOverviewSetting extends SettingRow {
  const LibraryOverviewSetting({required super.label});
}

/// 音乐目录列表和「添加文件夹」，一组里画多行。
class LibraryFoldersSetting extends SettingRow {
  const LibraryFoldersSetting({required super.label});
}

/// 曲库页顶部标签的顺序和显示，一组里每个标签一行，可拖动排序。
class LibraryTabsSetting extends SettingRow {
  const LibraryTabsSetting({required super.label});
}

/// 整行是一个文字按钮；[danger] 为红色。有 [run] 时点击执行它，否则提示 [message]。
class LinkSetting extends SettingRow {
  const LinkSetting({
    required super.label,
    super.sub,
    required this.message,
    this.danger = false,
    this.run,
  });
  final String message;
  final bool danger;
  final Future<void> Function(BuildContext)? run;
}

/// 打开外部网址，例如商店页。说明行显示去掉协议的网址，长按复制。
/// 所在分组设了 [SettingSection.tiles] 时画成图标格子，用 [icon] 和较短的 [tile] 名称。
class WebLinkSetting extends SettingRow {
  WebLinkSetting({
    required super.label,
    required this.url,
    this.icon,
    this.tile,
  }) : super(sub: url.replaceAll(RegExp(r'^https?://|/$'), ''));
  final String url;
  final IconData? icon;
  final String? tile;
}

/// 带右箭头的入口行：有 [pageId] 时推入那张设置子页面，否则提示 [message]。
class NavSetting extends SettingRow {
  const NavSetting({
    required super.label,
    super.sub,
    this.message = '',
    this.pageId,
  });
  final String message;
  final String? pageId;
}

class FolderSetting extends SettingRow {
  const FolderSetting({required super.label, super.sub});
}

/// 自由填写的文字，例如本机名称。点开输入框修改，空白不保存。
class TextSetting extends SettingRow {
  const TextSetting(this.key, {required super.label, this.maxLength = 32});
  final String key;
  final int maxLength;
}

/// Echo Link 附近的电脑：页面在前台时搜索局域网并列出来，点一下配对或连接。
class NearbyComputersSetting extends SettingRow {
  const NearbyComputersSetting();
}

class DeviceSetting extends SettingRow {
  const DeviceSetting({required super.label, super.sub, this.online = false});
  final bool online;
}

class AccountSetting extends SettingRow {
  const AccountSetting(this.key, {required super.label});
  final String key;
}

/// 进入下一级页面的入口，右侧显示该功能是否开启及当前值。
class SubPageSetting extends SettingRow {
  const SubPageSetting(
    this.pageId, {
    required super.label,
    required this.icon,
    required this.status,
    this.audioEffect = false,
    super.visible,
    super.dim,
  });
  final String pageId;
  final IconData icon;
  final bool audioEffect;

  /// (右侧文字, 是否生效)。不生效时文字变淡、不亮绿点。入口本身始终可进入。
  final (String, bool) Function(SettingsController s) status;
}

/// 十段图示均衡器：预设胶囊和可拖动曲线，增益存在 `eq0`…`eq9`。
class EqualizerSetting extends SettingRow {
  const EqualizerSetting({super.visible, super.dim}) : super(label: '');
}

/// 左右声道平衡，存在 `balance`，−1 全左、1 全右。
class BalanceSetting extends SettingRow {
  const BalanceSetting({required super.label, super.dim});
}

/// MSEB 单项参数的刻度条，存在 `mseb.<band>`，−100…100；[low]、[high] 是两端的听感词。
class MsebBandSetting extends SettingRow {
  const MsebBandSetting(
    this.band, {
    required super.label,
    required this.low,
    required this.high,
    super.dim,
  });
  final PlaybackMsebBand band;
  final String low, high;
}

/// MSEB 预设入口：内置预设和个人预设在同一个弹层里选择、保存和交换。
class MsebPresetSetting extends SettingRow {
  const MsebPresetSetting({required super.label, super.dim});
}

/// 「跟随系统 / 浅色 / 深色」三张小样卡片，存在 `theme`。
class ThemeModeSetting extends SettingRow {
  const ThemeModeSetting() : super(label: '');
}

/// 定时深色的时间轴和起止时刻，存在 `darkStart`、`darkEnd`。
class ThemeScheduleSetting extends SettingRow {
  const ThemeScheduleSetting({super.visible}) : super(label: '');
}

/// 自定义背景的预览和换图、取景、移除操作。
class BackgroundSetting extends SettingRow {
  const BackgroundSetting({required super.label});
}

/// 自定义背景的一键风格小样。
class BackgroundLooksSetting extends SettingRow {
  const BackgroundLooksSetting({required super.label});
}

/// 自定义背景的「微调」：五项参数共用一条滑块。
class BackgroundTuneSetting extends SettingRow {
  const BackgroundTuneSetting({required super.label});
}

/// 自定义背景的「显示在」：底栏四个标签各自开关。
class BackgroundTabsSetting extends SettingRow {
  const BackgroundTabsSetting({required super.label});
}

/// 原生播放需要用户授权 USB DAC 时出现的一行。
class UsbPermissionSetting extends SettingRow {
  const UsbPermissionSetting() : super(label: '');
}

@immutable
class SettingNotice {
  const SettingNotice({
    required this.when,
    required this.text,
    required this.action,
    required this.key,
    required this.value,
  });
  final SettingTest when;
  final String text, action, key;
  final Object value;
}

@immutable
class SettingSection {
  const SettingSection({
    this.title,
    this.footer,
    this.notice,
    this.plain = false,
    this.centerFooter = false,
    this.tiles = false,
    this.visible,
    required this.rows,
  });

  /// 整组依赖其他设置时，不满足就连标题和卡片一起收起。
  final SettingTest? visible;

  /// 不放进卡片，直接铺在页面背景上，例如关于页顶部的应用信息。
  final bool plain;

  /// 整组都是 [WebLinkSetting] 时，排成一排图标格子而不是卡片里的行。
  final bool tiles;

  /// 注释居中并多留些间距，用作页尾署名。
  final bool centerFooter;
  final String? title, footer;
  final SettingNotice? notice;
  final List<SettingRow> rows;
}

@immutable
class SettingPage {
  const SettingPage({
    required this.id,
    required this.title,
    required this.icon,
    required this.summary,
    required this.sections,
    this.parent,
    this.hero = false,
  });
  final String id, title;

  /// 第一组是页面自带的头图（例如关于页的字标），不再画大标题。
  final bool hero;

  /// 子页面所属的上一级页面标题，用于搜索结果路径。
  final String? parent;
  final IconData icon;
  final String Function(SettingsController s, OutputInfo out) summary;
  final List<SettingSection> sections;

  String rowId(int section, int row) => '$id.$section.$row';
}

bool _effectsOff(SettingsController s) => localDspBypassed(s);
bool _usb(SettingsController s) =>
    supportsAndroidAudioControls && s.flag('usbExclusive');

bool _upsampling(SettingsController s) =>
    s.pcmUpsampling != LocalPcmUpsamplingMode.off;

bool _hasBackground(SettingsController s) => s.text('bgImage').isNotEmpty;

List<SettingSection> backgroundSections(AppLocalizations l10n) => [
  SettingSection(
    plain: true,
    rows: [
      BackgroundSetting(label: l10n.customBackground),
      ToggleSetting(
        'showIntroImage',
        label: l10n.showIntroImage,
        visible: (s) => s.text('bgIntroImage').isNotEmpty,
      ),
    ],
  ),
  SettingSection(
    title: l10n.backgroundLooks,
    plain: true,
    visible: _hasBackground,
    rows: [BackgroundLooksSetting(label: l10n.backgroundLooks)],
  ),
  SettingSection(
    title: l10n.backgroundTune,
    visible: _hasBackground,
    rows: [BackgroundTuneSetting(label: l10n.backgroundTune)],
  ),
  SettingSection(
    title: l10n.backgroundShowOn,
    footer: l10n.backgroundShowOnFooter,
    visible: _hasBackground,
    rows: [BackgroundTabsSetting(label: l10n.backgroundShowOn)],
  ),
];

SettingSection playbackTransitionSection(AppLocalizations l10n) =>
    SettingSection(
      title: l10n.playbackTransitions,
      rows: [
        OpenSetting(
          label: l10n.openSignalPath,
          sub: l10n.gaplessPlayback,
          detail: (context) {
            final s = SettingsScope.of(context);
            final player = PlayerScope.of(context);
            final transition = PlaybackTransition.of(s);
            final restriction = transitionRestriction(
              l10n,
              player,
              s,
              includePlayPause: true,
            );
            return [
              transition.summary(l10n, s),
              if (restriction != null)
                restriction
              else if (transition == PlaybackTransition.gapless)
                l10n.gaplessDetail,
            ].join('\n');
          },
          run: openCurrentSignalPath,
        ),
        ToggleSetting(
          'playPauseFade',
          label: l10n.playPauseFade,
          sub: l10n.playPauseFadeDetail,
        ),
        ToggleSetting(
          'trackFade',
          label: l10n.trackFade,
          sub: l10n.trackFadeDetail,
        ),
        SliderSetting(
          'trackFadeSeconds',
          label: l10n.fadeDuration,
          min: .5,
          max: 5,
          divisions: 9,
          format: (v) => l10n.fadeSeconds(v),
          visible: (s) => s.flag('trackFade'),
        ),
        ToggleSetting(
          'smartTransition',
          label: l10n.smartTransition,
          sub: l10n.smartTransitionDetail,
        ),
        ToggleSetting(
          'keepOutro',
          label: l10n.keepOutro,
          sub: l10n.keepOutroDetail,
          visible: (s) => s.flag('smartTransition'),
        ),
      ],
    );

String _none(SettingsController s, OutputInfo o) => '';

/// 歌词样式选择，设置页和播放设置共用。
ChoiceSetting lyricsStyleSetting(AppLocalizations l10n) => ChoiceSetting(
  LyricsAppearance.styleKey,
  label: l10n.lyricsStyle,
  dimIn: (context, _) =>
      PluginScope.maybeOf(
        context,
      )?.activeAppearance(AppearanceKind.lyricsStyle) !=
      null,
  options: [
    for (final (id, _) in LyricsAppearance.styleOptions)
      (id, lyricsStyleDetail(l10n, id)),
  ],
);

String? lyricsStyleDetail(AppLocalizations l10n, String id) => switch (id) {
  '流光' => l10n.lyricsAuroraDetail,
  '消息' => l10n.lyricsChatDetail,
  'Terminal Code' => l10n.lyricsTerminalDetail,
  CatbotLyrics.id => l10n.lyricsCatbotDetail,
  JizuraLyrics.id => l10n.jizuraStyleDetail,
  RetroPlayerLyrics.metro => l10n.lyricsRetroMetroDetail,
  RetroPlayerLyrics.terminal => l10n.lyricsRetroTerminalDetail,
  RetroPlayerLyrics.immersive => l10n.lyricsRetroImmersiveDetail,
  RetroPlayerLyrics.sleeve => l10n.lyricsRetroSleeveDetail,
  final id when id == LegacyLyricsLook.typePoster.id =>
    l10n.lyricsLegacyTypePosterDetail,
  final id when id == LegacyLyricsLook.scrapbook.id =>
    l10n.lyricsLegacyScrapbookDetail,
  final id when id == LegacyLyricsLook.halftone.id =>
    l10n.lyricsLegacyHalftoneDetail,
  final id when id == LegacyLyricsLook.pixelMosaic.id =>
    l10n.lyricsLegacyPixelMosaicDetail,
  final id when id == LegacyLyricsLook.contours.id =>
    l10n.lyricsLegacyContoursDetail,
  final id when id == LegacyLyricsLook.dither.id =>
    l10n.lyricsLegacyDitherDetail,
  final id when id == LegacyLyricsLook.glyphField.id =>
    l10n.lyricsLegacyGlyphFieldDetail,
  final id when id == LegacyLyricsLook.fullCover.id =>
    l10n.lyricsLegacyFullCoverDetail,
  final id when id == LegacyLyricsLook.grooveSpiral.id =>
    l10n.lyricsLegacyGrooveSpiralDetail,
  _ => HyperlaneLook.byId[id]?.detail(l10n),
};

/// 设置页里进入「歌词样式」独立页面（`LyricsStylePage`）的一行。
SubPageSetting lyricsStylePageSetting(AppLocalizations l10n) => SubPageSetting(
  'lyricsStyle',
  label: l10n.lyricsStyle,
  icon: Icons.lyrics_outlined,
  status: (s) => (
    settingValueLabel(l10n, LyricsAppearance.styleKey, s.text('lyricsStyle')),
    false,
  ),
);

/// 选中「Afterglow」样式时，歌词设置里进入它的设置页（`JizuraSettingsPage`）的一行。
SubPageSetting jizuraPageSetting(AppLocalizations l10n) => SubPageSetting(
  'jizura',
  label: l10n.jizuraOpenSettings,
  icon: Icons.movie_filter_outlined,
  visible: (s) => LyricsAppearance.of(s).style is JizuraLyrics,
  status: (s) => (
    JizuraOptions.label(l10n, JizuraOptions.theme, s.text(JizuraOptions.theme)),
    false,
  ),
);

/// 设置页里进入「逐字高亮」独立页面（`WordHighlightPage`）的一行。
SubPageSetting wordHighlightPageSetting(AppLocalizations l10n) =>
    SubPageSetting(
      'wordHighlight',
      label: l10n.wordHighlight,
      icon: Icons.text_fields_rounded,
      status: (s) => (
        s.flag('wordHighlight')
            ? settingValueLabel(l10n, WordEffect.key, s.text(WordEffect.key))
            : l10n.close,
        false,
      ),
    );

ChoiceSetting shuffleRuleSetting(AppLocalizations l10n) => ChoiceSetting(
  'shuffleMode',
  label: l10n.shuffleMode,
  note: l10n.shuffleRulesDetail,
  options: [
    (LocalShuffleRule.complete.name, l10n.randomShuffleDetail),
    (LocalShuffleRule.allowRepeats.name, l10n.shuffleAllowRepeatsDetail),
    (LocalShuffleRule.avoidRecent.name, l10n.shuffleAvoidRecentDetail),
    (LocalShuffleRule.avoidRecent100.name, l10n.shuffleAvoidRecent100Detail),
  ],
  onSelected: (context, settings, value) {
    final rule = LocalShuffleRule.values.byName(value);
    settings.setShuffleRule(rule);
    context
        .getInheritedWidgetOfExactType<ConnectedDevice>()
        ?.controller
        ?.setShuffleRule(LinkShuffleRule.values.byName(value));
    if (rule == LocalShuffleRule.complete) {
      PlayerScope.read(context).playMode = PlayMode.shuffle;
    }
  },
);

bool _hasDspControls(SettingsController s) =>
    s.flag('dspLimiter') ||
    s.text('dspCompressor') != 'off' ||
    (s.text('dspStereo') == 'crossfeed' && s.number('dspCrossfeed') > 0) ||
    (supportsAndroidAudioControls &&
        s.text('dspStereo') == 'hrtf' &&
        s.number('dspHrtf') > 0);

bool _eqOff(SettingsController s) => _effectsOff(s) || !s.flag('eqOn');
bool _headphoneOff(SettingsController s) =>
    _effectsOff(s) || !s.flag('headphoneOn');

/// 首页「音效」右侧：Bit-Perfect 时不生效；否则列出开着的效果。
String _effectsSummary(AppLocalizations l10n, SettingsController s) {
  if (s.dspFailed) return l10n.dspApplyFailed;
  if (_effectsOff(s)) return l10n.bitPerfectEffectsDisabled;
  final on = [
    if (s.flag('eqOn')) l10n.equalizer,
    if (s.flag('headphoneOn')) l10n.headphoneCorrection,
    if (channelRoutingActive(s)) l10n.channelRouting,
    if (loudnessActive(s)) l10n.loudnessSettings,
    if (msebActive(s)) 'MSEB',
    if (_hasDspControls(s)) l10n.dspTitle,
    if (supportsAndroidAudioControls && s.flag('soundPresetOn'))
      soundPresetLabel(l10n, s.soundPreset),
  ];
  return switch (on.length) {
    0 => l10n.close,
    1 => on.single,
    _ => l10n.activeEffectsCount(on.length),
  };
}

SettingNotice _effectsNotice(AppLocalizations l10n) => SettingNotice(
  when: _effectsOff,
  text: l10n.effectsBypassedNotice,
  action: l10n.disableBitPerfect,
  key: 'bitPerfect',
  value: false,
);

bool settingPageAvailable(String id) =>
    supportsAndroidAudioControls ||
    !const {
      'usbAdvanced', 'soundPresets', 'upsampling', 'plugins', 'backup',
      'pluginAppearance', 'pluginLyricsAppearance', 'scrobble', 'diagnostics',
      'aiLyrics', 'lastfm', 'permissions',
    }.contains(id);

Iterable<SettingPage> _settingPages(AppLocalizations l10n) =>
    _allSettingPages(l10n).where((page) => settingPageAvailable(page.id));

List<SettingPage> _allSettingPages(AppLocalizations l10n) => <SettingPage>[
  SettingPage(
    id: 'plugins',
    title: l10n.plugins,
    icon: Icons.extension_outlined,
    summary: _none,
    sections: const [],
  ),
  SettingPage(
    id: 'sound',
    title: l10n.soundAndOutput,
    icon: Icons.graphic_eq_rounded,
    summary: (s, o) => o.exclusive ? l10n.usbExclusive : l10n.systemOutputShort,
    sections: [
      SettingSection(
        rows: [
          InfoSetting(label: l10n.outputDevice, value: (s, o) => o.device),
          InfoSetting(
            label: l10n.currentFormat,
            value: (s, o) =>
                o.dsdMode == null ? o.format : '${o.mode} · ${o.format}',
          ),
          if (supportsAndroidAudioControls) const UsbPermissionSetting(),
          if (AppUpdates.isAndroid)
            ActionSetting(
              label: l10n.outputSoundProfile,
              button: l10n.outputSoundProfileManage,
              run: openSoundSchemes,
            ),
        ],
      ),
      SettingSection(
        title: l10n.audioInterruptionsGroup,
        rows: [
          ToggleSetting(
            'mixWithOtherApps',
            label: l10n.mixWithOtherApps,
            sub: l10n.mixWithOtherAppsDetail,
          ),
          if (supportsAndroidAudioControls) ...[
            ChoiceSetting(
              'audioInterruptionPolicy',
              label: l10n.audioInterruption,
              options: [('duck', null), ('pause', null)],
              dim: (s) => s.flag('mixWithOtherApps'),
            ),
            ToggleSetting(
              'pauseOnMute',
              label: l10n.pauseOnMute,
              sub: l10n.pauseOnMuteDetail,
            ),
          ],
        ],
      ),
      if (supportsAndroidAudioControls)
        SettingSection(
          title: 'USB',
          rows: [
            ToggleSetting(
              'usbExclusive',
              label: l10n.exclusiveOutput,
              sub: l10n.bypassSystemMixer,
            ),
            ToggleSetting('bitPerfect', label: 'Bit-Perfect', visible: _usb),
            ToggleSetting(
              'usbAuto',
              label: l10n.requestExclusiveOnStartup,
              visible: _usb,
            ),
            ChoiceSetting(
              'dsdMode',
              label: 'DSD',
              visible: _usb,
              options: [
                (LocalDsdMode.auto.name, l10n.autoDsdDetail),
                (LocalDsdMode.native.name, l10n.nativeDsdDetail),
                (LocalDsdMode.dop.name, l10n.dopDetail),
                (LocalDsdMode.pcm.name, l10n.pcmDetail),
              ],
            ),
            SubPageSetting(
              'usbAdvanced',
              label: l10n.usbAdvanced,
              icon: Icons.tune_rounded,
              status: (_) => ('', false),
              visible: _usb,
            ),
            if (AppUpdates.isAndroid)
              OpenSetting(
                label: l10n.usbDiagnostics,
                icon: Icons.monitor_heart_outlined,
                run: showUsbDiagnostics,
              ),
          ],
        ),
      SettingSection(
        title: l10n.headphones,
        rows: [
          ToggleSetting('pauseOnUnplug', label: l10n.pauseOnUnplug),
          ToggleSetting(
            'resumeOnReconnect',
            label: l10n.resumeOnReconnect,
            dim: (s) => !s.flag('pauseOnUnplug'),
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'usbAdvanced',
    title: l10n.usbAdvanced,
    parent: l10n.soundAndOutput,
    icon: Icons.usb_rounded,
    summary: _none,
    sections: [
      SettingSection(
        footer: l10n.usbFixedFormatDetail,
        rows: [
          ChoiceSetting(
            'usbSampleRate',
            label: l10n.usbFixedRate,
            options: [
              ('0', null),
              for (final hz in usbSampleRates) ('$hz', null),
            ],
            dim: _effectsOff,
          ),
          ChoiceSetting(
            'usbBitDepth',
            label: l10n.usbFixedDepth,
            options: [('0', null), ('16', null), ('24', null), ('32', null)],
            dim: _effectsOff,
          ),
          ChoiceSetting(
            'usbChannels',
            label: l10n.usbFixedChannels,
            options: [('0', null), ('1', null), ('2', null)],
            dim: _effectsOff,
          ),
        ],
      ),
      SettingSection(
        rows: [
          ToggleSetting('usbKeepAlive', label: l10n.usbKeepAliveOn),
          OpenSetting(
            label: l10n.usbKeepAliveForDac,
            detail: usbKeepAliveDetail,
            run: chooseUsbKeepAlive,
          ),
          OpenSetting(
            label: l10n.usbDopLimit,
            detail: usbDopLimitDetail,
            run: chooseUsbDopLimit,
          ),
          ChoiceSetting(
            'usbVolumeMode',
            label: l10n.usbVolumeMode,
            options: [('software', null), ('auto', l10n.usbVolumeAutoDetail)],
            dim: _effectsOff,
          ),
          ChoiceSetting(
            'usbBufferMode',
            label: l10n.usbBufferMode,
            options: [
              ('stable', l10n.usbBufferStableDetail),
              ('balanced', null),
            ],
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'effects',
    title: l10n.effects,
    icon: Icons.tune_rounded,
    summary: (s, o) => _effectsSummary(l10n, s),
    sections: [
      SettingSection(
        rows: [
          InfoSetting(
            label: l10n.dspApplyFailed,
            visible: (s) => s.dspFailed,
            value: _none,
          ),
          ToggleSetting(
            'bitPerfect',
            label: 'Bit-Perfect',
            sub: l10n.bitPerfectDetail,
            visible: _usb,
          ),
          if (isIosAudioHost)
            InfoSetting(
              label: l10n.iosDspStatus,
              value: (_, output) => iosDspDetail(l10n, output),
            ),
          OpenSetting(
            label: l10n.signalPath,
            icon: Icons.route_rounded,
            detail: currentSignalDetail,
            run: openCurrentSignalPath,
          ),
          OpenSetting(
            label: l10n.soundSchemes,
            icon: Icons.bookmarks_outlined,
            detail: soundSchemeDetail,
            run: openSoundSchemes,
          ),
        ],
      ),
      SettingSection(
        rows: [
          SubPageSetting(
            'eq',
            label: l10n.equalizer,
            icon: Icons.equalizer_rounded,
            audioEffect: true,
            status: (s) => s.flag('eqOn')
                ? (activeEqualizerLabel(s, l10n), true)
                : (l10n.close, false),
          ),
          SubPageSetting(
            'headphoneEq',
            label: l10n.headphoneCorrection,
            icon: Icons.headphones_rounded,
            audioEffect: true,
            status: (s) => s.flag('headphoneOn')
                ? (s.text('headphone'), true)
                : (l10n.close, false),
          ),
          SubPageSetting(
            'balance',
            label: l10n.channelRouting,
            icon: Icons.swap_horiz_rounded,
            audioEffect: true,
            status: (s) {
              final active = channelRoutingActive(s);
              final balance = s.number('balance');
              return (
                !s.flag('channelRoutingOn')
                    ? l10n.close
                    : active && balance == 0
                    ? l10n.dspEnabled
                    : formatBalance(balance, l10n),
                active,
              );
            },
          ),
          SubPageSetting(
            'mseb',
            label: 'MSEB',
            icon: Icons.waves_rounded,
            audioEffect: true,
            status: (s) => (
              s.flag('msebOn')
                  ? msebPresetLabel(l10n, currentMsebPreset(s))
                  : l10n.close,
              msebActive(s),
            ),
          ),
          SubPageSetting(
            'loudness',
            label: l10n.loudnessSettings,
            icon: Icons.volume_up_rounded,
            audioEffect: true,
            status: (s) => loudnessActive(s)
                ? (l10n.dspEnabled, true)
                : (l10n.close, false),
          ),
          SubPageSetting(
            'dsp',
            label: l10n.dspTitle,
            icon: Icons.tune_rounded,
            audioEffect: true,
            status: (s) => _hasDspControls(s)
                ? (l10n.dspEnabled, true)
                : (l10n.close, false),
          ),
          if (supportsAndroidAudioControls)
            SubPageSetting(
              'soundPresets',
              label: l10n.soundPresets,
              icon: Icons.graphic_eq_rounded,
              audioEffect: true,
              status: (s) => s.flag('soundPresetOn')
                  ? (soundPresetLabel(l10n, s.soundPreset), true)
                  : (l10n.close, false),
            ),
          SubPageSetting(
            'upsampling',
            label: l10n.pcmUpsampling,
            icon: Icons.trending_up_rounded,
            audioEffect: true,
            visible: (_) => supportsPcmUpsampling,
            status: (s) => s.pcmUpsampling == LocalPcmUpsamplingMode.off
                ? (l10n.close, false)
                : (pcmUpsamplingLabel(l10n, s.pcmUpsampling), _usb(s)),
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'eq',
    title: l10n.equalizer,
    parent: l10n.effects,
    icon: Icons.equalizer_rounded,
    summary: _none,
    sections: [
      SettingSection(
        notice: _effectsNotice(l10n),
        rows: [ToggleSetting('eqOn', label: l10n.equalizer, dim: _effectsOff)],
      ),
      SettingSection(
        rows: [
          EqualizerSetting(dim: _eqOff),
          SliderSetting(
            'eqPreamp',
            label: l10n.preampGain,
            min: -12,
            max: 0,
            divisions: 24,
            format: formatGain,
            dim: _eqOff,
          ),
          ActionSetting(
            label: l10n.restoreFlat,
            button: l10n.reset,
            message: l10n.equalizerReset,
            apply: resetEqualizer,
            dim: _eqOff,
          ),
        ],
        footer: l10n.avoidClipping,
      ),
    ],
  ),
  SettingPage(
    id: 'headphoneEq',
    title: l10n.headphoneCorrection,
    parent: l10n.effects,
    icon: Icons.headphones_rounded,
    summary: _none,
    sections: [
      SettingSection(
        notice: _effectsNotice(l10n),
        footer: l10n.autoEqDetail,
        rows: [
          ToggleSetting(
            'headphoneOn',
            label: l10n.headphoneCorrection,
            dim: _effectsOff,
          ),
        ],
      ),
      SettingSection(
        rows: [
          ChoiceSetting(
            'headphone',
            label: l10n.headphoneModel,
            dim: _headphoneOff,
            options: [
              for (final model in headphoneDspProfiles.keys)
                (
                  model,
                  model == 'Apple AirPods Pro 2' ? l10n.autoEqAnc : 'AutoEq',
                ),
            ],
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'balance',
    title: l10n.channelRouting,
    parent: l10n.effects,
    icon: Icons.swap_horiz_rounded,
    summary: _none,
    sections: channelRoutingSections(l10n, _effectsNotice(l10n), _effectsOff),
  ),
  SettingPage(
    id: 'mseb',
    title: 'MSEB',
    parent: l10n.effects,
    icon: Icons.waves_rounded,
    summary: _none,
    sections: msebSections(l10n, _effectsNotice(l10n), _effectsOff),
  ),
  SettingPage(
    id: 'loudness',
    title: l10n.loudnessSettings,
    parent: l10n.effects,
    icon: Icons.volume_up_rounded,
    summary: _none,
    sections: loudnessSections(l10n, _effectsNotice(l10n), _effectsOff),
  ),
  SettingPage(
    id: 'dsp',
    title: l10n.dspTitle,
    parent: l10n.effects,
    icon: Icons.tune_rounded,
    summary: _none,
    sections: [
      SettingSection(
        notice: _effectsNotice(l10n),
        rows: [
          InfoSetting(
            label: l10n.dspApplyFailed,
            visible: (s) => s.dspFailed,
            value: _none,
          ),
          ToggleSetting('dspLimiter', label: l10n.dspLimiter, dim: _effectsOff),
          SliderSetting(
            'dspLimiterCeiling',
            label: l10n.dspCeiling,
            min: -6,
            max: -.1,
            divisions: 59,
            format: formatGain,
            visible: (s) => s.flag('dspLimiter'),
            dim: _effectsOff,
          ),
          SegmentSetting(
            'dspCompressor',
            label: l10n.dspCompressor,
            options: ['off', 'gentle', 'night'],
            dim: _effectsOff,
          ),
        ],
      ),
      SettingSection(
        footer: l10n.dspStereoDetail,
        rows: [
          ChoiceSetting(
            'dspStereo',
            label: l10n.dspStereo,
            options: [
              ('off', null),
              ('crossfeed', null),
              if (supportsAndroidAudioControls) ('hrtf', null),
            ],
            value: (s) => isIosAudioHost && s.text('dspStereo') == 'hrtf'
                ? 'off'
                : s.text('dspStereo'),
            dim: _effectsOff,
          ),
          SliderSetting(
            'dspCrossfeed',
            label: l10n.dspStrength,
            min: 0,
            max: .6,
            divisions: 12,
            format: (v) => '${(v * 100).round()}%',
            visible: (s) => s.text('dspStereo') == 'crossfeed',
            dim: _effectsOff,
          ),
          if (supportsAndroidAudioControls)
            SliderSetting(
              'dspHrtf',
              label: l10n.dspStrength,
              min: 0,
              max: 1,
              divisions: 20,
              format: (v) => '${(v * 100).round()}%',
              visible: (s) => s.text('dspStereo') == 'hrtf',
              dim: _effectsOff,
            ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'soundPresets',
    title: l10n.soundPresets,
    parent: l10n.effects,
    icon: Icons.graphic_eq_rounded,
    summary: _none,
    sections: [
      SettingSection(
        notice: _effectsNotice(l10n),
        footer: l10n.soundPresetsDetail,
        rows: [
          InfoSetting(
            label: l10n.dspApplyFailed,
            visible: (s) => s.dspFailed,
            value: _none,
          ),
          ToggleSetting(
            'soundPresetOn',
            label: l10n.soundPresetsEnabled,
            dim: _effectsOff,
          ),
          ChoiceSetting(
            'soundPreset',
            label: l10n.soundPresetsPick,
            options: [
              for (final preset in PlaybackSoundPreset.values)
                (preset.id, null),
            ],
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'upsampling',
    title: l10n.pcmUpsampling,
    parent: l10n.effects,
    icon: Icons.trending_up_rounded,
    summary: _none,
    sections: [
      SettingSection(
        notice: _effectsNotice(l10n),
        footer: l10n.pcmUpsamplingUsbOnly,
        rows: [
          ChoiceSetting(
            pcmUpsamplingKey,
            label: l10n.pcmUpsampling,
            note: l10n.pcmUpsamplingNote,
            options: pcmUpsamplingChoices(l10n),
          ),
          ChoiceSetting(
            pcmReconstructionKey,
            label: l10n.pcmReconstruction,
            note: l10n.pcmReconstructionNote,
            visible: _upsampling,
            options: pcmReconstructionChoices(l10n),
          ),
          ChoiceSetting(
            pcmVoicingKey,
            label: l10n.pcmVoicing,
            note: l10n.pcmVoicingNote,
            audition: true,
            visible: _upsampling,
            options: pcmVoicingChoices(l10n),
          ),
          InfoSetting(
            label: l10n.pcmUpsamplingStatus,
            visible: _upsampling,
            value: (s, o) => pcmUpsamplingStatus(l10n, s, o),
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'playback',
    title: l10n.play,
    icon: Icons.play_circle_outline_rounded,
    summary: _none,
    sections: [
      if (supportsAndroidAudioControls) playbackTransitionSection(l10n),
      if (supportsAndroidAudioControls)
        SettingSection(
          title: l10n.playbackBehavior,
          rows: [
            ToggleSetting(
              'restartTrackOnLaunch',
              label: l10n.restartTrackOnLaunch,
            ),
            ToggleSetting(
              'hidePlayerStatusBar',
              label: l10n.hidePlayerStatusBar,
            ),
            ToggleSetting('mediaModeButton', label: l10n.mediaModeButton),
            ToggleSetting(
              'mediaStopButton',
              label: l10n.mediaStopButton,
              sub: l10n.systemMediaLayout,
            ),
            ToggleSetting('stopOnTaskRemoved', label: l10n.stopOnTaskRemoved),
          ],
        ),
      SettingSection(
        rows: [
          if (supportsAndroidAudioControls) shuffleRuleSetting(l10n),
          ToggleSetting('haptics', label: l10n.haptics),
          ToggleSetting(
            'swipeTrackHaptics',
            label: l10n.swipeTrackHaptics,
            visible: (s) => s.flag('haptics'),
          ),
        ],
      ),
      SettingSection(
        rows: [
          ToggleSetting(
            keyboardShortcutsKey,
            label: l10n.keyboardShortcuts,
            sub: l10n.keyboardShortcutsDetail,
          ),
          OpenSetting(
            label: l10n.keyboardShortcutsHelp,
            run: showKeyboardShortcutsHelp,
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'lyrics',
    title: l10n.lyrics,
    icon: Icons.notes_rounded,
    summary: _none,
    sections: [
      SettingSection(
        rows: [
          ToggleSetting(
            'onlineLyrics',
            label: l10n.onlineLyrics,
            sub: l10n.onlineLyricsDetail,
          ),
          if (AppUpdates.isAndroid)
            SubPageSetting(
              'aiLyrics',
              label: l10n.aiLyrics,
              icon: Icons.auto_awesome_outlined,
              status: (s) => (
                'NLA v3',
                s.flag('aiLyricsTiming') ||
                    s.flag('aiLyricsCalibrate') ||
                    s.flag('aiLyricsMatch'),
              ),
            ),
          ChoiceSetting(
            'lyricsPriority',
            label: l10n.lyricsPriority,
            options: [('内嵌歌词', null), ('同名 .lrc 文件', null), ('网络歌词', null)],
          ),
        ],
      ),
      SettingSection(
        title: l10n.nowPlayingPage,
        footer: l10n.lyricsAppearanceDetail,
        rows: [
          if (!isIosAudioHost)
            SubPageSetting(
              'pluginLyricsAppearance',
              label: l10n.pluginLyricsAppearance,
              icon: Icons.extension_outlined,
              status: (_) => ('', false),
            ),
          lyricsStylePageSetting(l10n),
          jizuraPageSetting(l10n),
          if (AppUpdates.isAndroid || isIosAudioHost)
            ActionSetting(
              label: l10n.lyricsFont,
              button: l10n.lyricsFontImport,
              run: changeLyricsFont,
            ),
          SliderSetting(
            'lyricsSize',
            label: l10n.textSize,
            min: 16,
            max: 30,
            divisions: 14,
            format: (v) => '${v.round()}',
            lyricPreview: true,
          ),
          ToggleSetting('centerLyrics', label: l10n.centerLyrics),
          wordHighlightPageSetting(l10n),
          ToggleSetting(
            'estimateWordTiming',
            label: l10n.estimateWordTiming,
            sub: l10n.estimateWordTimingDetail,
            visible: (s) => s.flag('wordHighlight'),
          ),
          ToggleSetting('lyricsPronunciation', label: l10n.lyricsPronunciation),
          ToggleSetting(
            'highlightRomanization',
            label: l10n.highlightRomanization,
            visible: (s) => s.flag('wordHighlight') &&
                (s.flag('lyricsPronunciation') || s.flag('translation')),
          ),
          ToggleSetting('translation', label: l10n.translation),
        ],
      ),
      SettingSection(
        title: l10n.outsidePlayer,
        rows: [
          ToggleSetting('miniLyrics', label: l10n.miniPlayerLyrics),
          ToggleSetting(
            'scrollMiniLyrics',
            label: l10n.scrollMiniLyrics,
            visible: (s) => s.flag('miniLyrics'),
          ),
          ToggleSetting('miniTranslation', label: l10n.miniTranslation,
              visible: (s) => s.flag('miniLyrics')),
          if (AppUpdates.isAndroid) ...[
            ToggleSetting('lockLyrics', label: l10n.notificationLyrics),
            ToggleSetting('outsideTranslation', label: l10n.outsideTranslation),
            ToggleSetting(
              'statusLyrics',
              label: l10n.statusBarLyrics,
              sub: l10n.floatingPermissionDetail,
            ),
            ToggleSetting(
              'floatLyrics',
              label: l10n.floatingLyrics,
              sub: l10n.floatingPermissionDetail,
            ),
            ActionSetting(
              label: l10n.floatingLyricsPermission,
              button: l10n.openSystemAppInfo,
              run: (_) =>
                  const PlaybackLyricsPresentation().openOverlayPermission(),
            ),
          ],
        ],
      ),
      SettingSection(
        footer: l10n.bluetoothDelayDetail,
        rows: [
          ToggleSetting('btDelayOn', label: l10n.bluetoothDelay),
          SliderSetting(
            'btDelay',
            label: l10n.bluetoothDelayAmount,
            min: 0,
            max: 400,
            divisions: 20,
            format: (v) => '${v.round()} ms',
            visible: (s) => s.flag('btDelayOn'),
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'library',
    title: l10n.library,
    icon: Icons.library_music_outlined,
    summary: _none,
    sections: isIosAudioHost ? [
      SettingSection(
        title: l10n.iosLocalFiles,
        footer: l10n.iosFilesDetail,
        rows: [
          OpenSetting(
            label: l10n.iosImportAudio,
            icon: Icons.file_open_outlined,
            run: (context) => importIosMusic(context),
          ),
          OpenSetting(
            label: l10n.iosImportFolder,
            icon: Icons.folder_open_rounded,
            run: (context) => importIosMusic(context, folder: true),
          ),
        ],
      ),
      SettingSection(
        rows: [
          ToggleSetting('openSongsOnLaunch', label: l10n.openSongsOnLaunch),
          ToggleSetting('showTrackDuration', label: l10n.showTrackDuration),
          ToggleSetting('showTrackSize', label: l10n.showTrackSize),
          ToggleSetting(
            'formatTags',
            label: l10n.showFormatTags,
            sub: l10n.showFormatTagsDetail,
          ),
        ],
      ),
    ] : [
      SettingSection(
        plain: true,
        rows: [LibraryOverviewSetting(label: l10n.rescan)],
      ),
      SettingSection(
        title: l10n.folders,
        rows: [LibraryFoldersSetting(label: l10n.libraryAddFolder)],
      ),
      SettingSection(
        title: l10n.scan,
        rows: [
          OpenSetting(
            label: l10n.scanRulesTitle,
            value: (context) async {
              final source = LibraryOverviewScope.maybeOf(context);
              if (source == null) return null;
              final seconds =
                  (await source.importSettings.read()).minDurationMs ~/ 1000;
              return seconds > 0
                  ? l10n.scanRulesMinDuration(seconds)
                  : l10n.doNotIgnore;
            },
            run: (context) async {
              final source = LibraryOverviewScope.maybeOf(context);
              if (source == null) {
                showEchoToast(context, l10n.libraryRepairNeedsDevice);
                return;
              }
              await openScanRules(context, source.importSettings);
            },
          ),
          ToggleSetting(
            'watchFolders',
            label: l10n.watchFolders,
            sub: l10n.watchFoldersDetail,
          ),
          OpenSetting(
            label: l10n.scanDiscover,
            run: (context) async {
              final source = LibraryOverviewScope.maybeOf(context);
              if (source == null) {
                showEchoToast(context, l10n.libraryRepairNeedsDevice);
                return;
              }
              await Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      DirectoryPlaylistsPage(settings: source.importSettings),
                ),
              );
            },
          ),
        ],
      ),
      SettingSection(
        title: l10n.libraryTabs,
        footer: l10n.libraryTabsFooter,
        rows: [LibraryTabsSetting(label: l10n.libraryTabs)],
      ),
      SettingSection(
        rows: [
          OpenSetting(
            label: l10n.libraryRepair,
            sub: l10n.libraryRepairDetail,
            run: (context) async {
              final library = LocalMusicLibrary.device;
              if (library == null ||
                  TagEditorHost.maybeOf(context)?.isPreview == true) {
                showEchoToast(context, l10n.libraryRepairNeedsDevice);
                return;
              }
              await Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => LibraryRepairPage(library: library),
                ),
              );
            },
          ),
          if (AppUpdates.isAndroid) ...[
            OpenSetting(
              label: l10n.hiddenTracks,
              run: (context) async {
                if (TagEditorHost.maybeOf(context)?.isPreview == true) {
                  showEchoToast(context, l10n.libraryRepairNeedsDevice);
                  return;
                }
                await Navigator.push<void>(context, MaterialPageRoute(
                  builder: (_) => const HiddenTracksPage(),
                ));
              },
            ),
            ToggleSetting('openSongsOnLaunch', label: l10n.openSongsOnLaunch),
            ToggleSetting(
              'libraryBottomSearch',
              label: l10n.libraryBottomSearch,
            ),
          ],
          ToggleSetting('showTrackDuration', label: l10n.showTrackDuration),
          ToggleSetting('showTrackSize', label: l10n.showTrackSize),
          ToggleSetting('showTrackFolder', label: l10n.showTrackFolder),
          ToggleSetting(
            'formatTags',
            label: l10n.showFormatTags,
            sub: l10n.showFormatTagsDetail,
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'scrobble',
    title: l10n.listeningHistory,
    icon: Icons.history_rounded,
    summary: _none,
    sections: [
      if (AppUpdates.isAndroid)
        SettingSection(
          footer: l10n.scrobbleDetail,
          rows: [
            SubPageSetting(
              'lastfm',
              label: 'Last.fm',
              icon: Icons.music_note_rounded,
              status: (_) => ('', false),
            ),
            AccountSetting('listenbrainz', label: 'ListenBrainz'),
          ],
        ),
    ],
  ),
  if (AppUpdates.isAndroid)
    SettingPage(
      id: 'lastfm',
      title: 'Last.fm',
      parent: l10n.listeningHistory,
      icon: Icons.music_note_rounded,
      summary: _none,
      sections: const [],
    ),
  SettingPage(
    id: 'appearance',
    title: l10n.appearance,
    icon: Icons.contrast_rounded,
    summary: (s, o) => s.flag('scheduledDark')
        ? l10n.themeScheduledShort
        : settingValueLabel(l10n, 'theme', s.text('theme')),
    sections: [
      SettingSection(
        footer: l10n.themeScheduleFooter,
        rows: [
          const ThemeModeSetting(),
          ToggleSetting('scheduledDark', label: l10n.scheduleDarkTheme),
          ThemeScheduleSetting(visible: (s) => s.flag('scheduledDark')),
        ],
      ),
      SettingSection(
        rows: [
          SubPageSetting(
            'themeGallery',
            label: l10n.themeGallery,
            icon: Icons.format_paint_outlined,
            status: (s) => (
              themePresetName(l10n, s.text(ThemePreset.key)),
              s.text(ThemePreset.key).isNotEmpty,
            ),
          ),
          SubPageSetting(
            'background',
            label: l10n.customBackground,
            icon: Icons.wallpaper_rounded,
            status: (s) => s.text('bgImage').isEmpty
                ? (l10n.backgroundOff, false)
                : (l10n.backgroundOnShort, true),
          ),
          if (!isIosAudioHost)
            SubPageSetting(
              'pluginAppearance',
              label: l10n.pluginAppearance,
              icon: Icons.palette_outlined,
              status: (_) => ('', false),
            ),
        ],
      ),
      SettingSection(
        rows: [
          SegmentSetting(
            'textSize',
            label: l10n.textSize,
            options: ['小', '标准', '大'],
          ),
          ToggleSetting('coverAccent', label: l10n.coverAccent),
          SegmentSetting(
            'motion',
            label: l10n.motion,
            options: ['完整', '减弱', '关闭'],
          ),
          ChoiceSetting(
            'language',
            label: l10n.language,
            options: [
              (systemLanguage, null),
              for (final locale in AppLocalizations.supportedLocales)
                (locale.toLanguageTag(), null),
            ],
          ),
        ],
      ),
      if (HomeScreenWidgets.supported)
        SettingSection(
          title: l10n.homeWidgetSection,
          footer: l10n.homeWidgetFooter,
          rows: [
            SegmentSetting(
              'widgetBackground',
              label: l10n.widgetBackground,
              options: ['solid', 'translucent', 'transparent'],
            ),
            SegmentSetting(
              'widgetTheme',
              label: l10n.widgetTheme,
              options: ['system', 'light', 'dark'],
            ),
          ],
        ),
    ],
  ),
  SettingPage(
    id: 'background',
    title: l10n.customBackground,
    parent: l10n.appearance,
    icon: Icons.wallpaper_rounded,
    summary: _none,
    sections: backgroundSections(l10n),
  ),
  if (AppUpdates.isAndroid)
    SettingPage(
      id: 'permissions',
      title: l10n.permissions,
      icon: Icons.verified_user_outlined,
      summary: _none,
      sections: [
        SettingSection(rows: [const AppPermissionsSetting()]),
        SettingSection(
          footer: l10n.appPermissionsSettingsHint,
          rows: [
            ActionSetting(
              label: l10n.manageInSystemSettings,
              button: l10n.openAppPermissionSettings,
              run: (_) => const AppPermissions().openSettings(),
            ),
          ],
        ),
      ],
    ),
  SettingPage(
    id: 'backup',
    title: l10n.backupPageTitle,
    icon: Icons.settings_backup_restore_rounded,
    summary: _none,
    sections: [
      SettingSection(
        footer: l10n.backupExcludesMusic,
        rows: [
          ActionSetting(
            label: l10n.exportBackup,
            button: l10n.export,
            run: exportLibraryBackup,
          ),
          ActionSetting(
            label: l10n.restoreBackup,
            button: l10n.choose,
            run: restoreLibraryBackup,
          ),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'echoPro',
    title: 'ECHO Pro',
    icon: Icons.workspace_premium_outlined,
    summary: _none,
    sections: [
      SettingSection(
        footer: l10n.echoProMobileDescription,
        rows: [
          WebLinkSetting(label: l10n.licenseSource, url: echoMobileSourceUrl),
        ],
      ),
    ],
  ),
  SettingPage(
    id: 'about',
    title: l10n.aboutPageTitle,
    icon: Icons.info_outline_rounded,
    summary: (_, _) => const String.fromEnvironment('FLUTTER_BUILD_NAME'),
    hero: true,
    sections: [
      SettingSection(
        plain: true,
        rows: [AboutVersionSetting(label: l10n.version)],
      ),
      SettingSection(
        tiles: true,
        rows: [
          WebLinkSetting(
            label: l10n.officialWebsite,
            url: echoWebsiteUrl,
            icon: Icons.language_rounded,
          ),
          WebLinkSetting(
            label: l10n.steamDesktop,
            url: echoSteamUrl,
            icon: Icons.desktop_windows_outlined,
            tile: 'Steam',
          ),
          WebLinkSetting(
            label: l10n.afdianSupport,
            url: echoAfdianUrl,
            icon: Icons.favorite_border_rounded,
          ),
        ],
      ),
      if (AppUpdates.isAndroid || const bool.fromEnvironment('ECHO_PREVIEW'))
        SettingSection(
          rows: [
            UpdatePanelSetting(label: l10n.checkForUpdates),
            ToggleSetting('autoUpdate', label: l10n.autoCheckForUpdates),
            ChoiceSetting(
              'updateSource',
              label: l10n.updateSource,
              note: l10n.updateSourceNote,
              options: [for (final id in AppUpdates.sources.keys) (id, null)],
              // 换源后马上按新的源再查一次。
              onSelected: (context, s, picked) {
                s.set('updateSource', picked);
                AppUpdateHost.recheck(context);
              },
            ),
          ],
        ),
      SettingSection(
        footer: l10n.feedbackGuidance,
        rows: [
          WebLinkSetting(
            label: l10n.reportIssue,
            url: '$echoMobileSourceUrl/issues',
          ),
        ],
      ),
      SettingSection(
        footer: '© 2026 $echoDeveloper',
        centerFooter: true,
        rows: [
          OpenSetting(
            label: l10n.onboardingReplay,
            run: (context) async => OnboardingReplay.maybeOf(context)?.call(),
          ),
          NavSetting(label: l10n.openSourceLicenses, pageId: 'licenses'),
          // 诊断记录由 Android 原生播放器产生。
          if (AppUpdates.isAndroid ||
              const bool.fromEnvironment('ECHO_PREVIEW'))
            NavSetting(label: l10n.diagnosticLogs, pageId: 'diagnostics'),
        ],
      ),
    ],
  ),
];

/// 首页三张卡片的分组，不写标题。
final settingGroups = [
  ['library', 'sound', 'effects', 'playback', 'lyrics'],
  [
    if (AppUpdates.isAndroid) 'permissions',
    'link',
    if (AppUpdates.isAndroid) 'scrobble',
  ],
  ['echoPro', 'appearance', 'plugins', 'backup', 'about'],
];

SettingPage _linkSettings(AppLocalizations l10n, String? deviceName) =>
    SettingPage(
      id: 'link',
      title: l10n.link,
      icon: Icons.devices_rounded,
      summary: (s, o) => deviceName ?? '',
      sections: [
        SettingSection(
          title: l10n.computer,
          rows: [
            if (deviceName != null)
              DeviceSetting(label: deviceName, sub: l10n.online, online: true),
            const NearbyComputersSetting(),
            LinkSetting(
              label: l10n.pairManually,
              message: l10n.pairFromLinkTab,
              run: pairManually,
            ),
          ],
        ),
        SettingSection(
          rows: [
            TextSetting('deviceName', label: l10n.deviceName),
            ToggleSetting(
              'linkAutoReconnect',
              label: l10n.linkReconnectOnDiscovery,
            ),
            ToggleSetting('handoff', label: l10n.showHandoffOnHome),
            if (AppUpdates.isAndroid)
              ChoiceSetting(
                'receivedPath',
                label: l10n.receivedTracksFolder,
                options: [('Music/ECHO', null), ('Download', null)],
              ),
          ],
        ),
      ],
    );

Map<String, SettingPage> settingsCatalog(
  AppLocalizations l10n, {
  String? deviceName,
}) => {
  for (final page in _settingPages(l10n)) page.id: page,
  'link': _linkSettings(l10n, deviceName),
};

SettingPage settingPage(
  AppLocalizations l10n,
  String id, {
  String? deviceName,
}) => settingsCatalog(l10n, deviceName: deviceName)[id]!;

@immutable
class SettingHit {
  const SettingHit({
    required this.page,
    required this.label,
    required this.path,
    this.rowId,
  });
  final SettingPage page;
  final String label, path;
  final String? rowId;
}

/// 在页面名、行名、说明、组名和选项里查找。
class SettingsSearchIndex {
  SettingsSearchIndex(AppLocalizations l10n, {String? deviceName}) {
    void add(SettingHit hit, List<String?> words) {
      final label = hit.label.toLowerCase();
      _entries.add((
        hit: hit,
        label: label,
        text: [hit.path, ...words.nonNulls].join('\n').toLowerCase(),
      ));
    }

    for (final p in [
      ..._settingPages(l10n),
      if (deviceName != null) _linkSettings(l10n, deviceName),
    ]) {
      final home = p.parent == null ? p.title : '${p.parent} › ${p.title}';
      add(
        SettingHit(page: p, label: p.title, path: p.parent ?? l10n.settings),
        [p.title],
      );
      for (var si = 0; si < p.sections.length; si++) {
        final sec = p.sections[si];
        for (var ri = 0; ri < sec.rows.length; ri++) {
          final r = sec.rows[ri];
          // 入口行不单独出结果，子页面本身已经在索引里。
          if (r is UsbPermissionSetting ||
              r is SubPageSetting ||
              r is NearbyComputersSetting) {
            continue;
          }
          final label = r.label.isNotEmpty ? r.label : (sec.title ?? p.title);
          add(
            SettingHit(
              page: p,
              label: label,
              path: sec.title == null ? home : '$home › ${sec.title}',
              rowId: p.rowId(si, ri),
            ),
            [
              r.label,
              r.sub,
              sec.title,
              ...switch (r) {
                AppPermissionsSetting() => [
                  l10n.musicAndAudio,
                  l10n.notifications,
                  l10n.requestAppPermission,
                ],
                ChoiceSetting(:final key, :final options) => [
                  for (final (value, description) in options) ...[
                    settingValueLabel(l10n, key, value),
                    description,
                  ],
                ],
                SegmentSetting(:final key, :final options) => [
                  for (final value in options)
                    settingValueLabel(l10n, key, value),
                ],
                EqualizerSetting() => [
                  'EQ',
                  l10n.band,
                  l10n.preset,
                  l10n.bass,
                  l10n.vocals,
                ],
                ThemeModeSetting() => [
                  l10n.followSystem,
                  l10n.lightTheme,
                  l10n.darkTheme,
                ],
                ThemeScheduleSetting() => [
                  l10n.themeDarkFrom,
                  l10n.themeLightFrom,
                ],
                BalanceSetting() => [
                  l10n.leftRight,
                  l10n.channel,
                  l10n.balanceShort,
                ],
                MsebBandSetting(:final low, :final high) => [low, high],
                BackgroundLooksSetting() => [
                  l10n.backgroundLookOriginal,
                  l10n.backgroundLookSoft,
                  l10n.backgroundLookFrost,
                  l10n.backgroundLookDim,
                  l10n.backgroundLookPale,
                ],
                BackgroundTuneSetting() => [
                  l10n.backgroundBlur,
                  l10n.backgroundBrightness,
                  l10n.backgroundSaturation,
                  l10n.backgroundVeil,
                  l10n.backgroundCardTint,
                  l10n.backgroundTuneReset,
                ],
                BackgroundTabsSetting() => [
                  l10n.home,
                  l10n.library,
                  l10n.link,
                  l10n.settings,
                ],
                MsebPresetSetting() => [
                  for (final id in builtInMsebPresets.keys)
                    msebPresetLabel(l10n, id),
                  l10n.msebSave,
                  l10n.msebImport,
                ],
                _ => const <String>[],
              },
              if (r is ToggleSetting && r.key == 'usbExclusive')
                l10n.usbSearchTerms,
            ],
          );
        }
      }
    }
  }

  final _entries = <({SettingHit hit, String label, String text})>[];

  List<SettingHit> search(String query) {
    final phrase = query.trim().toLowerCase();
    if (phrase.isEmpty) return const [];
    final terms = phrase.split(RegExp(r'\s+'));
    final exact = <SettingHit>[],
        prefixes = <SettingHit>[],
        labels = <SettingHit>[],
        other = <SettingHit>[];
    final seen = <(String, String)>{};
    for (final entry in _entries) {
      if (!terms.every(entry.text.contains)) continue;
      if (!seen.add((entry.hit.page.id, entry.hit.label))) continue;
      final bucket = entry.label == phrase
          ? exact
          : entry.label.startsWith(phrase)
          ? prefixes
          : terms.every(entry.label.contains)
          ? labels
          : other;
      bucket.add(entry.hit);
    }
    return [...exact, ...prefixes, ...labels, ...other];
  }
}

/// Settings keep their stored IDs when the display language changes.
String settingValueLabel(AppLocalizations l10n, String key, String value) {
  if (key.startsWith('jizura')) return JizuraOptions.label(l10n, key, value);
  switch (key) {
    case 'audioInterruptionPolicy':
      return value == 'pause' ? l10n.pause : l10n.audioDuck;
    case 'usbSampleRate':
      return value == '0'
          ? l10n.usbFollowSource
          : formatSampleRate(int.tryParse(value) ?? 0);
    case 'usbBitDepth':
      return value == '0' ? l10n.usbFollowSource : '$value bit';
    case 'usbChannels':
      return switch (value) {
        '1' => l10n.channelMonoSum,
        '2' => l10n.channelStereo,
        _ => l10n.usbFollowSource,
      };
    case 'usbVolumeMode':
      return value == 'auto' ? l10n.usbVolumeAuto : l10n.usbVolumeSoftware;
    case 'usbBufferMode':
      return value == 'balanced'
          ? l10n.usbBufferBalanced
          : l10n.usbBufferStable;
    case 'widgetBackground':
      return switch (value) {
        'translucent' => l10n.widgetBgTranslucent,
        'transparent' => l10n.widgetBgTransparent,
        _ => l10n.widgetBgSolid,
      };
    case 'widgetTheme':
      return switch (value) {
        'light' => l10n.widgetThemeLight,
        'dark' => l10n.widgetThemeDark,
        _ => l10n.widgetThemeSystem,
      };
  }
  if (key == 'updateSource') {
    return AppUpdates.sources[value] ?? l10n.updateSourceDirect;
  }
  if (key == 'msebPreset') return msebPresetLabel(l10n, value);
  if (key == 'replayGain' && value == '自动') return l10n.replayGainAuto;
  if (key == 'channelMode') {
    return switch (value) {
      'sum' => l10n.channelMonoSum,
      'left' => l10n.channelLeftOnly,
      'right' => l10n.channelRightOnly,
      _ => l10n.channelStereo,
    };
  }
  if (key == 'soundPreset') {
    return soundPresetLabel(l10n, PlaybackSoundPreset.fromId(value));
  }
  if (key == 'dspCompressor' || key == 'dspStereo') {
    return switch (value) {
      'gentle' => l10n.dspGentle,
      'night' => l10n.dspNight,
      'crossfeed' => l10n.dspCrossfeed,
      'hrtf' => l10n.dspHrtf,
      _ => l10n.offShort,
    };
  }
  if (key == WordEffect.key) {
    return switch (WordEffect.parse(value)) {
      WordEffect.flow => l10n.wordEffectFlow,
      WordEffect.ink => l10n.wordEffectInk,
      WordEffect.aurora => l10n.wordEffectAurora,
      WordEffect.rise => l10n.wordEffectRise,
      WordEffect.spotlight => l10n.wordEffectSpotlight,
      WordEffect.tracer => l10n.wordEffectTracer,
    };
  }
  if (key == LyricsAppearance.styleKey) {
    return switch (LyricsAppearance.resolve(style: value).style.name) {
      '流光' => l10n.lyricsAurora,
      RetroPlayerLyrics.metro => l10n.lyricsRetroMetro,
      RetroPlayerLyrics.terminal => l10n.lyricsRetroTerminal,
      RetroPlayerLyrics.immersive => l10n.lyricsRetroImmersive,
      RetroPlayerLyrics.sleeve => l10n.lyricsRetroSleeve,
      final id when id == LegacyLyricsLook.typePoster.id =>
        l10n.lyricsLegacyTypePoster,
      final id when id == LegacyLyricsLook.scrapbook.id =>
        l10n.lyricsLegacyScrapbook,
      final id when id == LegacyLyricsLook.halftone.id =>
        l10n.lyricsLegacyHalftone,
      final id when id == LegacyLyricsLook.pixelMosaic.id =>
        l10n.lyricsLegacyPixelMosaic,
      final id when id == LegacyLyricsLook.contours.id =>
        l10n.lyricsLegacyContours,
      final id when id == LegacyLyricsLook.dither.id => l10n.lyricsLegacyDither,
      final id when id == LegacyLyricsLook.glyphField.id =>
        l10n.lyricsLegacyGlyphField,
      final id when id == LegacyLyricsLook.fullCover.id =>
        l10n.lyricsLegacyFullCover,
      final id when id == LegacyLyricsLook.grooveSpiral.id =>
        l10n.lyricsLegacyGrooveSpiral,
      final name => HyperlaneLook.byId[name]?.label(l10n) ?? name,
    };
  }
  if (key == 'language') return appLanguageLabel(l10n, value);
  if (key == pcmReconstructionKey) {
    final filter =
        LocalPcmReconstruction.values.asNameMap()[value] ??
        LocalPcmReconstruction.kaiser;
    return pcmReconstructionLabel(l10n, filter);
  }
  if (key == pcmVoicingKey) {
    final voicing =
        LocalPcmVoicing.values.asNameMap()[value] ?? LocalPcmVoicing.reference;
    return pcmVoicingLabel(l10n, voicing);
  }
  if (key == pcmUpsamplingKey) {
    final mode =
        LocalPcmUpsamplingMode.values.asNameMap()[value] ??
        LocalPcmUpsamplingMode.off;
    return pcmUpsamplingLabel(l10n, mode);
  }
  if (key == 'dsdMode') {
    return switch (LocalDsdMode.values.byName(value)) {
      LocalDsdMode.auto => l10n.autoDsd,
      LocalDsdMode.native => l10n.nativeDsd,
      LocalDsdMode.dop => 'DoP',
      LocalDsdMode.pcm => l10n.convertToPcm,
    };
  }
  if (key == 'shuffleMode') {
    return switch (LocalShuffleRule.values.byName(value)) {
      LocalShuffleRule.complete => l10n.randomShuffle,
      LocalShuffleRule.allowRepeats => l10n.shuffleAllowRepeats,
      LocalShuffleRule.avoidRecent => l10n.shuffleAvoidRecent,
      LocalShuffleRule.avoidRecent100 => l10n.shuffleAvoidRecent100,
    };
  }
  return switch (value) {
    '30 秒' => l10n.thirtySeconds,
    '60 秒' => l10n.sixtySeconds,
    '不忽略' => l10n.doNotIgnore,
    '关' => l10n.offShort,
    '关闭' => l10n.close,
    '内嵌歌词' => l10n.embeddedLyrics,
    '减弱' => l10n.reducedMotion,
    '同名 .lrc 文件' => l10n.matchingLrc,
    '大' => l10n.largeText,
    '完整' => l10n.fullMotion,
    '客厅手机' => l10n.livingRoomPhone,
    '小' => l10n.smallText,
    '我的手机' => l10n.myPhone,
    '扩散场' => l10n.diffuseField,
    '按专辑' => l10n.byAlbum,
    '按曲目' => l10n.byTrack,
    '标准' => l10n.standardText,
    '浅色' => l10n.lightTheme,
    '深色' => l10n.darkTheme,
    '网络歌词' => l10n.onlineLyrics,
    '跟随系统' => l10n.followSystem,
    _ => value,
  };
}
