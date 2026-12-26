import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/bit_perfect.dart';
import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/segmented_switch.dart';
import '../../design/swap.dart';
import '../../design/text_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../backdrop/background_looks.dart';
import '../backdrop/background_panel.dart';
import '../backdrop/background_tabs.dart';
import '../backdrop/background_tune.dart';
import '../connect/hub/nearby_computers.dart';
import '../player/player_controller.dart';
import '../player/player_options.dart';
import 'about_hero.dart';
import 'app_update_host.dart';
import 'link_tiles.dart';
import 'balance_view.dart';
import 'library_folder_list.dart';
import 'library_tab_list.dart';
import 'library_overview_card.dart';
import 'mseb_preset_sheet.dart';
import 'mseb_ruler.dart';
import 'output_info.dart';
import 'settings_catalog.dart';
import 'settings_controller.dart';
import 'local_audio_capabilities.dart';
import 'settings_nav.dart';
import 'theme_mode_view.dart';
import 'theme_schedule_view.dart';
import '../../design/glass.dart';
import '../../design/echo_dialog.dart';

/// 开关、滑块的强调色：默认黑白，打开「强调色跟随封面」后用当前封面色。
Color settingsAccent(BuildContext context) {
  final c = EchoColors.of(context);
  return SettingsScope.of(context).flag('coverAccent')
      ? c.tintInk(CoverTint.of(context))
      : c.fg;
}

bool rowVisible(BuildContext context, SettingRow row) {
  if (row is UsbPermissionSetting) {
    return OutputInfo.of(context).needsPermission;
  }
  return row.visible?.call(SettingsScope.of(context)) ?? true;
}

/// 分隔线起点：有图标的行从图标右侧开始。
double rowInset(SettingRow row) =>
    row is FolderSetting ||
        row is DeviceSetting ||
        row is SubPageSetting ||
        (row is OpenSetting && row.icon != null) ||
        row is NearbyComputersSetting
    ? 62
    : 16;

const _chevron = 20.0;

class SettingRowView extends StatelessWidget {
  const SettingRowView({super.key, required this.row});
  final SettingRow row;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final dimIn = switch (row) {
      ChoiceSetting(:final dimIn) => dimIn,
      _ => null,
    };
    final dimmed =
        (row.dim?.call(s) ?? false) || (dimIn?.call(context, s) ?? false);
    final child = switch (row) {
      final ToggleSetting r => _ToggleRow(row: r),
      final ChoiceSetting r => _ChoiceRow(row: r),
      final SegmentSetting r => _SegmentRow(row: r),
      final SliderSetting r => _SliderRow(row: r),
      final InfoSetting r => _InfoRow(row: r),
      AppPermissionsSetting() => const _AppPermissionsRow(),
      AboutVersionSetting() => AboutHero(
        accent: settingsAccent(context),
        playing: PlayerScope.of(context).playing,
        haptics: SettingsScope.of(context).flag('haptics'),
      ),
      final WebLinkSetting r => _WebLinkRow(row: r),
      UpdatePanelSetting() => const _UpdateRow(),
      final ActionSetting r => _ActionRow(row: r),
      final OpenSetting r => _OpenRow(row: r),
      LibraryOverviewSetting() => const LibraryOverviewCard(),
      LibraryFoldersSetting() => const LibraryFolderList(),
      LibraryTabsSetting() => const LibraryTabList(),
      final LinkSetting r => _LinkRow(
        label: r.label,
        sub: r.sub,
        danger: r.danger,
        onTap: () =>
            r.run != null ? r.run!(context) : showEchoToast(context, r.message),
      ),
      final NavSetting r => _NavRow(row: r),
      final FolderSetting r => _FolderRow(row: r),
      final DeviceSetting r => _DeviceRow(row: r),
      final TextSetting r => _TextRow(row: r),
      NearbyComputersSetting() => const NearbyComputers(),
      final AccountSetting r => _AccountRow(row: r),
      final SubPageSetting r => _SubPageRow(row: r),
      // 均衡器有独立页面（features/equalizer），目录里这一行只供设置搜索。
      EqualizerSetting() => const SizedBox.shrink(),
      BalanceSetting() => const BalanceView(),
      final MsebBandSetting r => MsebRuler(row: r),
      MsebPresetSetting(:final label) => MsebPresetRow(label: label),
      ThemeModeSetting() => const ThemeModeView(),
      ThemeScheduleSetting() => const ThemeScheduleView(),
      BackgroundSetting() => const BackgroundPanel(),
      BackgroundLooksSetting() => const BackgroundLooksRow(),
      BackgroundTuneSetting() => const BackgroundTunePanel(),
      BackgroundTabsSetting() => const BackgroundTabsRow(),
      UsbPermissionSetting() => _LinkRow(
        label: context.l10n.grantUsbAccess,
        sub: context.l10n.usbPermissionDetail,
        onTap: PlayerScope.read(context).requestUsbAccess,
      ),
    };
    if (row.dim == null && dimIn == null) return child;
    return IgnorePointer(
      ignoring: dimmed,
      child: AnimatedOpacity(
        opacity: dimmed ? .4 : 1,
        duration: Motion.of(context, Motion.medium),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

/// 行的基本排版：左边标题和说明，右边控件。单行 52 高，带说明时由内容撑开。
class SettingRowBody extends StatelessWidget {
  const SettingRowBody({
    super.key,
    required this.label,
    this.sub,
    this.leading,
    this.trailing,
    this.labelColor,
  });

  final String label;
  final String? sub;
  final Widget? leading, trailing;
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 14, trailing == null ? 16 : 12, 14),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      height: 22 / 16,
                      color: labelColor ?? c.fg,
                    ),
                  ),
                  if (sub != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: AnimatedSwitcher(
                        duration: Motion.of(context, Motion.fast),
                        child: Text(
                          sub!,
                          key: ValueKey(sub),
                          style: TextStyle(
                            fontSize: 13,
                            height: 18 / 13,
                            color: c.fg2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        ),
      ),
    );
  }
}

/// 右侧数值：换值时上下淡入淡出，数字等宽。
class SettingValueText extends StatelessWidget {
  const SettingValueText(this.value, {super.key, this.color});
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 260)),
      switchInCurve: Motion.emphasized,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: anim.drive(
            Tween(begin: const Offset(0, .25), end: Offset.zero),
          ),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerRight,
        children: [...previous, ?current],
      ),
      child: Text(
        value,
        key: ValueKey(value),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          height: 22 / 16,
          color: color ?? c.fg2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

Widget _chevronIcon(BuildContext context) => Icon(
  Icons.chevron_right_rounded,
  size: _chevron,
  color: EchoColors.of(context).fg3,
);

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({required this.row});
  final ToggleSetting row;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final player = PlayerScope.of(context);
    // 原生播放时，独占开关读写播放服务的真实状态。
    final nativeExclusive = row.key == 'usbExclusive' && player.isNative;
    final value = nativeExclusive ? player.exclusive : s.flag(row.key);
    void set(bool v) {
      if (nativeExclusive) {
        player.setExclusive(v);
      } else {
        s.set(row.key, v);
      }
    }

    return PressHighlight(
      onTap: () => set(!value),
      semanticLabel: row.label,
      child: SettingRowBody(
        label: row.label,
        sub: (row.key == 'eqOn' || row.key == 'headphoneOn') && s.dspFailed
            ? context.l10n.equalizerSyncFailed
            : row.sub,
        trailing: EchoSwitch(
          value: value,
          onChanged: set,
          activeColor: row.key == 'bitPerfect'
              ? BitPerfectBadge.accent(context)
              : settingsAccent(context),
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.row});
  final ChoiceSetting row;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final value = row.value?.call(s) ?? s.text(row.key);
    final l10n = context.l10n;
    String label(String option) => settingValueLabel(l10n, row.key, option);
    return PressHighlight(
      semanticLabel: l10n.itemSummary(row.label, label(value)),
      onTap: () async {
        final picked = await showChoiceSheet(
          context,
          title: row.label,
          options: row.options,
          selected: value,
          optionLabel: label,
          note: row.note,
          onAudition: row.audition ? (option) => s.set(row.key, option) : null,
        );
        if (picked == null || !context.mounted) return;
        if (row.onSelected case final onSelected?) {
          onSelected(context, s, picked);
        } else {
          s.set(row.key, picked);
        }
      },
      child: SettingRowBody(
        label: row.label,
        sub: row.sub,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: SettingValueText(label(value)),
            ),
            _chevronIcon(context),
          ],
        ),
      ),
    );
  }
}

class _SegmentRow extends StatelessWidget {
  const _SegmentRow({required this.row});
  final SegmentSetting row;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final c = EchoColors.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        row.label.isEmpty ? 12 : 14,
        16,
        row.label.isEmpty ? 12 : 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (row.label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                row.label,
                style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
              ),
            ),
          SegmentedSwitch(
            segments: [
              for (final o in row.options)
                (settingValueLabel(context.l10n, row.key, o), null),
            ],
            index: row.options
                .indexOf(s.text(row.key))
                .clamp(0, row.options.length - 1),
            onChanged: (i) => s.set(row.key, row.options[i]),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({required this.row});
  final SliderSetting row;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final c = EchoColors.of(context);
    final v = s.number(row.key);
    final accent = settingsAccent(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.label,
                  style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
                ),
              ),
              Text(
                row.format(v),
                style: TextStyle(
                  fontSize: 16,
                  height: 22 / 16,
                  color: c.fg2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              activeTrackColor: accent,
              inactiveTrackColor: c.hair,
              thumbColor: const Color(0xFFFFFFFF),
              overlayColor: const Color(0x00000000),
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 12,
                elevation: 3,
                pressedElevation: 6,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: SizedBox(
              height: 28,
              child: Slider(
                value: v.clamp(row.min, row.max),
                min: row.min,
                max: row.max,
                divisions: row.divisions,
                semanticFormatterCallback: row.format,
                onChanged: (x) => s.set(row.key, x),
              ),
            ),
          ),
          if (row.lyricPreview)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: Motion.of(
                        context,
                        const Duration(milliseconds: 140),
                      ),
                      curve: Curves.easeOut,
                      style: TextStyle(
                        fontSize: v,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: c.fg,
                      ),
                      child: const Text(
                        '我曾经跨过山和大海',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'I once crossed mountains and seas',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: c.fg2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 软件更新：左边是状态（新版本号与说明、检查或下载进度），右边是当前可做的一步。
class _UpdateRow extends StatelessWidget {
  const _UpdateRow();

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return AppUpdateBuilder(
      builder: (context, status) => AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.emphasized,
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: SettingRowBody(
                label: status.release ?? l10n.softwareUpdate,
                sub: status.message.isEmpty ? null : status.message,
                // 检查中、下载百分比、操作按钮之间淡入淡出，不硬切。
                trailing: Swap(
                  alignment: AlignmentDirectional.centerEnd,
                  child: switch (status) {
                    AppUpdateStatus(:final actionLabel?, :final onAction) =>
                      SettingsSmallButton(
                        key: ValueKey(('action', actionLabel)),
                        label: actionLabel,
                        onTap: onAction,
                      ),
                    AppUpdateStatus(:final progress?) => Padding(
                      key: const ValueKey('progress'),
                      padding: const EdgeInsets.only(right: 4),
                      child: ValueListenableBuilder(
                        valueListenable: progress,
                        builder: (_, percent, _) =>
                            SettingValueText('$percent%'),
                      ),
                    ),
                    AppUpdateStatus(checking: true) => Padding(
                      key: const ValueKey('checking'),
                      padding: const EdgeInsets.only(right: 6),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: c.fg3,
                        ),
                      ),
                    ),
                    _ => const SizedBox.shrink(key: ValueKey('none')),
                  },
                ),
              ),
            ),
            if (status.progress case final progress?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: ValueListenableBuilder(
                  valueListenable: progress,
                  builder: (_, percent, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(1.5),
                    child: SizedBox(
                      height: 3,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: c.hair),
                          AnimatedFractionallySizedBox(
                            duration: Motion.of(context, Motion.medium),
                            curve: Curves.easeOutCubic,
                            alignment: AlignmentDirectional.centerStart,
                            widthFactor: (percent / 100).clamp(0.0, 1.0),
                            child: ColoredBox(color: settingsAccent(context)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 外部网址：点按交给系统打开，打不开或长按时复制网址。
class _WebLinkRow extends StatelessWidget {
  const _WebLinkRow({required this.row});
  final WebLinkSetting row;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      semanticLabel: row.label,
      onTap: () => openWebLink(context, row.url),
      onLongPress: () => copyWebLink(context, row.url),
      child: SettingRowBody(
        label: row.label,
        sub: row.sub,
        trailing: Padding(
          padding: const EdgeInsets.only(right: 2),
          child: Icon(Icons.north_east_rounded, size: 18, color: c.fg3),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.row});
  final InfoSetting row;

  @override
  Widget build(BuildContext context) => SettingRowBody(
    label: row.label,
    sub: row.sub,
    trailing: SettingValueText(
      row.value(SettingsScope.of(context), OutputInfo.of(context)),
    ),
  );
}

/// 设置行右侧的小胶囊按钮。
class SettingsSmallButton extends StatelessWidget {
  const SettingsSmallButton({
    super.key,
    required this.label,
    required this.onTap,
    this.semanticLabel,
  });
  final String label;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .93,
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      child: GlassCard(
        height: 32,
        radius: 16,
        color: c.fg.withValues(alpha: .08),
        glassColor: c.surfaceHigh,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        child: ExcludeSemantics(
          excluding: semanticLabel != null,
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Text(
              label,
              key: ValueKey(label),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: c.fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatefulWidget {
  const _ActionRow({required this.row});
  final ActionSetting row;

  @override
  State<_ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends State<_ActionRow> {
  bool _busy = false;

  Future<void> _tap() async {
    if (_busy) return;
    final row = widget.row;
    if (row.run case final run?) {
      setState(() => _busy = true);
      try {
        await run(context);
      } on Exception {
        if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    row.apply?.call(SettingsScope.read(context));
    if (row.message case final message?) showEchoToast(context, message);
  }

  @override
  Widget build(BuildContext context) => SettingRowBody(
    label: widget.row.label,
    sub: widget.row.sub,
    trailing: SettingsSmallButton(
      label: _busy ? context.l10n.loading : widget.row.button,
      onTap: _tap,
    ),
  );
}

class _OpenRow extends StatefulWidget {
  const _OpenRow({required this.row});
  final OpenSetting row;

  @override
  State<_OpenRow> createState() => _OpenRowState();
}

class _OpenRowState extends State<_OpenRow> {
  String? _value;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _load();
  }

  Future<void> _load() async {
    final read = widget.row.value;
    if (read == null) return;
    try {
      final value = await read(context);
      if (mounted && value != _value) setState(() => _value = value);
    } on Exception {
      // 读不到就只显示箭头。
    }
  }

  Future<void> _open() async {
    try {
      await widget.row.run(context);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.row.detail?.call(context);
    final summary = detail ?? _value;
    final icon = widget.row.icon;
    return PressHighlight(
      onTap: _open,
      semanticLabel: summary == null
          ? widget.row.label
          : context.l10n.itemSummary(widget.row.label, summary),
      child: SettingRowBody(
        label: widget.row.label,
        sub: detail ?? widget.row.sub,
        leading: icon == null ? null : SettingTile(icon: icon),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_value case final value?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: SettingValueText(value),
              ),
            _chevronIcon(context),
          ],
        ),
      ),
    );
  }
}

class _AppPermissionsRow extends StatefulWidget {
  const _AppPermissionsRow();

  @override
  State<_AppPermissionsRow> createState() => _AppPermissionsRowState();
}

class _AppPermissionsRowState extends State<_AppPermissionsRow>
    with WidgetsBindingObserver {
  static const _permissions = AppPermissions();
  late var _status = _permissions.read();
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_requesting && state == AppLifecycleState.resumed) {
      setState(() {
        _status = _permissions.read();
      });
    }
  }

  Future<void> _request(Future<void> Function() request) async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      await request();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) {
        setState(() {
          _requesting = false;
          _status = _permissions.read();
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    Widget row(String label, bool? granted, Future<void> Function() request) =>
        SettingRowBody(
          label: label,
          sub: switch (granted) {
            true => l.allowed,
            false => l.permissionNotGranted,
            null => l.unknown,
          },
          trailing: granted == false
              ? SettingsSmallButton(
                  label: l.requestAppPermission,
                  semanticLabel: l.requestNamedAppPermission(label),
                  onTap: _requesting ? null : () => _request(request),
                )
              : null,
        );
    return FutureBuilder(
      future: _status,
      builder: (context, snapshot) => Column(
        children: [
          row(
            l.musicAndAudio,
            snapshot.data?.audio,
            _permissions.requestAudioAccess,
          ),
          row(
            l.notifications,
            snapshot.data?.notifications,
            _permissions.requestNotifications,
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.label,
    required this.onTap,
    this.sub,
    this.danger = false,
  });
  final String label;
  final String? sub;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: SettingRowBody(
        label: label,
        sub: sub,
        labelColor: danger
            ? (c.isDark ? const Color(0xFFFF6A6A) : const Color(0xFFE03B3B))
            : settingsAccent(context),
      ),
    );
  }
}

class _TextRow extends StatelessWidget {
  const _TextRow({required this.row});
  final TextSetting row;

  Future<void> _edit(
    BuildContext context,
    SettingsController s,
    String shown,
  ) async {
    final value = await showTextSheet(
      context,
      title: row.label,
      initial: shown,
      maxLength: row.maxLength,
    );
    if (value != null) s.set(row.key, value);
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final l10n = context.l10n;
    final shown = settingValueLabel(l10n, row.key, s.text(row.key));
    return PressHighlight(
      semanticLabel: l10n.itemSummary(row.label, shown),
      onTap: () => _edit(context, s, shown),
      child: SettingRowBody(
        label: row.label,
        sub: row.sub,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: SettingValueText(shown),
            ),
            _chevronIcon(context),
          ],
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.row});
  final NavSetting row;

  @override
  Widget build(BuildContext context) => PressHighlight(
    onTap: () => switch (row.pageId) {
      final pageId? => SettingsNav.of(context).open(pageId),
      null => showEchoToast(context, row.message),
    },
    semanticLabel: row.label,
    child: SettingRowBody(
      label: row.label,
      sub: row.sub,
      trailing: _chevronIcon(context),
    ),
  );
}

/// 行首的小图标方块；[dot] 为 true 时右上角亮绿点，false 为灰点。
class SettingTile extends StatelessWidget {
  const SettingTile({super.key, required this.icon, this.dot});
  final IconData icon;
  final bool? dot;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox.square(
      dimension: 32,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: c.surfaceHigh,
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: c.fg),
          ),
          if (dot != null)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: dot! ? const Color(0xFF7DCB98) : c.fg3,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.surface, width: 2.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SubPageRow extends StatelessWidget {
  const _SubPageRow({required this.row});
  final SubPageSetting row;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final (value, configured) = row.status(s);
    final bypassed =
        row.audioEffect &&
        configured &&
        (PlayerOptionsScope.maybeOf(context)?.target.isLocal ?? true) &&
        OutputInfo.of(context).direct;
    final on =
        configured &&
        !bypassed &&
        (!row.audioEffect ||
            (!localDspBypassed(s) &&
                (row.pageId == 'upsampling' || !s.dspFailed)));
    final status = bypassed ? context.l10n.audioEffectBypassed : value;
    return PressHighlight(
      onTap: () => SettingsNav.of(context).open(row.pageId),
      semanticLabel: context.l10n.itemSummary(row.label, status),
      child: SettingRowBody(
        label: row.label,
        leading: SettingTile(icon: row.icon, dot: on ? true : null),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: SettingValueText(status, color: on ? c.fg2 : c.fg3),
            ),
            _chevronIcon(context),
          ],
        ),
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({required this.row});
  final FolderSetting row;

  @override
  Widget build(BuildContext context) => SettingRowBody(
    label: row.label,
    sub: row.sub,
    leading: const SettingTile(icon: Icons.folder_outlined),
    trailing: SettingsSmallButton(
      label: context.l10n.remove,
      onTap: () => showEchoToast(context, context.l10n.removeFolderKeepsFiles),
    ),
  );
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.row});
  final DeviceSetting row;

  @override
  Widget build(BuildContext context) => PressHighlight(
    onTap: () =>
        showEchoToast(context, context.l10n.deviceManagementDetail(row.label)),
    semanticLabel: row.label,
    child: SettingRowBody(
      label: row.label,
      sub: row.sub,
      leading: SettingTile(icon: Icons.computer_rounded, dot: row.online),
      trailing: _chevronIcon(context),
    ),
  );
}

class _AccountRow extends StatefulWidget {
  const _AccountRow({required this.row});
  final AccountSetting row;

  @override
  State<_AccountRow> createState() => _AccountRowState();
}

class _AccountRowState extends State<_AccountRow> {
  static const _accounts = ScrobbleAccounts();
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.scrobbleAccountFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final l = context.l10n;
    var token = '';
    final approved = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.row.label),
        content: TextField(
          decoration: InputDecoration(labelText: l.scrobbleUserToken),
          autocorrect: false,
          enableSuggestions: false,
          obscureText: true,
          onChanged: (value) => token = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.connect),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    if (token.trim().isEmpty) {
      showEchoToast(context, l.scrobbleAccountFailed);
      return;
    }
    await _accounts.connectListenBrainz(token);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return StreamBuilder(
      stream: _accounts.status,
      builder: (context, snapshot) {
        final status = snapshot.data?[widget.row.key] as Map?;
        final connected = status?['connected'] == true;
        final user = status?['username'] as String?;
        final queued = status?['queued'] as int? ?? 0;
        final message = <String>[
          if (snapshot.hasError)
            l.scrobbleAccountFailed
          else if (connected)
            user?.isNotEmpty == true ? user! : l.connected
          else if (snapshot.hasData)
            l.disconnected
          else
            l.unknown,
          if (queued > 0) l.scrobbleQueued(queued),
        ];
        return SettingRowBody(
          label: widget.row.label,
          sub: message.join(' · '),
          trailing: !snapshot.hasData || _busy
              ? null
              : SettingsSmallButton(
                  label: connected ? l.disconnect : l.connect,
                  onTap: () => _run(
                    connected
                        ? () => _accounts.disconnect(widget.row.key)
                        : _connect,
                  ),
                ),
        );
      },
    );
  }
}

/// 卡片顶部的提示条，例如 Bit-Perfect 与音效冲突时。
class SettingNoticeStrip extends StatelessWidget {
  const SettingNoticeStrip({super.key, required this.notice});
  final SettingNotice notice;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    return Container(
      color: c.fg.withValues(alpha: .06),
      padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              notice.text,
              style: TextStyle(fontSize: 13, height: 18 / 13, color: c.fg),
            ),
          ),
          Pressable(
            scale: .94,
            semanticLabel: notice.action,
            onTap: () {
              s.set(notice.key, notice.value);
              if (notice.key == 'bitPerfect') {
                showEchoToast(context, context.l10n.bitPerfectDisabled);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Text(
                notice.action,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: c.fg,
                  decoration: TextDecoration.underline,
                  decorationColor: c.fg3,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
