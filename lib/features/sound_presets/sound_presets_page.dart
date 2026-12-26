import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/presence.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../equalizer/eq_controls.dart' show EqCompareRow;
import '../settings/settings_catalog.dart' show SettingNotice;
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart' show SettingNoticeStrip, settingsAccent;
import '../settings/settings_section.dart' show Reveal;
import '../settings/sound_preset_labels.dart';
import 'sound_preset_families.dart';
import 'sound_preset_tile.dart';
import 'sound_wave.dart';
import '../../design/page_surface.dart';
import '../../design/glass.dart';

/// 预设音效页：上面是当前音效的示意波形和按住对比，下面按听感分组列出全部预设。
///
/// 点选一个预设即选中并开启；顶栏开关只管开关，关掉时保留所选预设。
/// 设置存档持有选择与开关；本页不持有状态。
class SoundPresetsPage extends StatefulWidget {
  const SoundPresetsPage({super.key});

  @override
  State<SoundPresetsPage> createState() => _SoundPresetsPageState();
}

class _SoundPresetsPageState extends State<SoundPresetsPage> {
  SettingsController? _settings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = SettingsScope.read(context);
  }

  @override
  void dispose() {
    // 离开页面时不能停在「按住对比」状态。
    _settings?.soundPresetAuditionBypass = false;
    super.dispose();
  }

  static bool _effectsOff(SettingsController s) =>
      s.flag('usbExclusive') && s.flag('bitPerfect');

  void _pick(SettingsController s, PlaybackSoundPreset preset) {
    final bypassed = _effectsOff(s);
    if (s.flag('haptics')) EchoHaptics.selectionClick(context);
    s.setAll({
      'soundPreset': preset.id,
      // 被 Bit-Perfect 旁路时只记下选择，不替用户打开。
      if (!bypassed) 'soundPresetOn': true,
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final pad = MediaQuery.paddingOf(context);
    final accent = settingsAccent(context);
    final on = s.flag('soundPresetOn');
    final bypassed = _effectsOff(s);
    final holding = s.soundPresetAuditionBypass;
    final live = on && !bypassed;
    final current = s.soundPreset;

    final status = bypassed
        ? l10n.inactive
        : !on
        ? l10n.eqOffState
        : holding
        ? l10n.eqListeningOriginal
        : l10n.dspEnabled;

    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          _Header(
            title: l10n.soundPresets,
            value: on,
            enabled: !bypassed,
            onChanged: (v) => s.set('soundPresetOn', v),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: pad.bottom + 24),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              children: [
                for (final (i, w) in <Widget>[
                  Reveal(
                    visible: bypassed,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: SettingNoticeStrip(
                          notice: SettingNotice(
                            when: _effectsOff,
                            text: l10n.effectsBypassedNotice,
                            action: l10n.disableBitPerfect,
                            key: 'bitPerfect',
                            value: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _Hero(
                      preset: current,
                      label: soundPresetLabel(l10n, current),
                      meta:
                          '${soundPresetFamilyLabel(l10n, soundPresetFamily(current))}'
                          ' · ${soundPresetDetail(l10n, current)}',
                      status: status,
                      failed: s.dspFailed && live,
                      live: live,
                      holding: holding,
                      hint: !on && !bypassed
                          ? l10n.soundPresetTapToEnable
                          : null,
                      accent: accent,
                      compare: EqCompareRow(
                        holding: holding,
                        enabled: live,
                        detail: l10n.soundPresetCompareDetail,
                        onHold: (v) => s.soundPresetAuditionBypass = v && live,
                      ),
                    ),
                  ),
                  for (final MapEntry(key: family, value: presets)
                      in soundPresetFamilies.entries)
                    _FamilySection(
                      title: soundPresetFamilyLabel(l10n, family),
                      count: presets.length,
                      children: [
                        for (final p in presets)
                          SoundPresetTile(
                            preset: p,
                            label: soundPresetLabel(l10n, p),
                            detail: soundPresetDetail(l10n, p),
                            selected: p == current,
                            live: live && !holding,
                            accent: accent,
                            onTap: () => _pick(s, p),
                          ),
                      ],
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 14, 32, 0),
                    child: Text(
                      l10n.soundPresetsDetail,
                      style: TextStyle(
                        fontSize: 12,
                        height: 18 / 12,
                        color: c.fg3,
                      ),
                    ),
                  ),
                ].indexed)
                  StaggerIn(order: i, child: w),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 当前音效：名称、所属分组与说明、一段会动的示意波形，底部是按住对比。
class _Hero extends StatelessWidget {
  const _Hero({
    required this.preset,
    required this.label,
    required this.meta,
    required this.status,
    required this.failed,
    required this.live,
    required this.holding,
    required this.hint,
    required this.accent,
    required this.compare,
  });

  final PlaybackSoundPreset preset;
  final String label, meta, status;
  final bool failed, live, holding;
  final String? hint;
  final Color accent;
  final Widget compare;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final d = Motion.of(context, Motion.medium);
    final waveColor = live ? accent : c.fg3;
    return GlassCard(
      radius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.soundPresetCurrent,
                    style: TextStyle(fontSize: 12, color: c.fg3),
                  ),
                ),
                _StatusPill(
                  text: status,
                  lit: live && !holding,
                  accent: accent,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
            child: AnimatedSwitcher(
              duration: d,
              switchInCurve: Motion.emphasized,
              switchOutCurve: Motion.exit,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, ?current],
              ),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .25),
                    end: Offset.zero,
                  ).animate(a),
                  child: child,
                ),
              ),
              child: Column(
                key: ValueKey(preset),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 26,
                      height: 34 / 26,
                      fontWeight: FontWeight.w700,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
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
          SizedBox(
            height: 112,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: SoundWave(
                      preset: preset,
                      color: waveColor,
                      amplitude: !live ? .3 : (holding ? 0 : 1),
                      animate: live && !holding,
                      strokeWidth: 2.4,
                      samples: 96,
                    ),
                  ),
                ),
                if (hint != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 10,
                    child: Text(
                      hint!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: c.fg3),
                    ),
                  ),
              ],
            ),
          ),
          // 应用失败的说明展开、收起，不把对比区突然顶下去。
          Presence(
            visible: failed,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                l10n.dspApplyFailed,
                style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg2),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.line),
          compare,
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.text,
    required this.lit,
    required this.accent,
  });
  final String text;
  final bool lit;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final d = Motion.of(context, Motion.medium);
    return AnimatedContainer(
      duration: d,
      curve: Motion.emphasized,
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: lit ? accent.withValues(alpha: .14) : c.surfaceHigh,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: d,
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: lit ? accent : c.fg3,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              height: 1,
              color: lit ? c.fg : c.fg2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 一组预设：小标题加两列网格。同一行两格等高。
class _FamilySection extends StatelessWidget {
  const _FamilySection({
    required this.title,
    required this.count,
    required this.children,
  });
  final String title;
  final int count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Row(
              children: [
                Text(title, style: TextStyle(fontSize: 13, color: c.fg2)),
                const SizedBox(width: 6),
                Text('$count', style: TextStyle(fontSize: 13, color: c.fg3)),
              ],
            ),
          ),
          for (var i = 0; i < children.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: children[i]),
                  const SizedBox(width: 10),
                  Expanded(
                    child: i + 1 < children.length
                        ? children[i + 1]
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final bool value, enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Pressable(
            scale: .86,
            onTap: () => Navigator.of(context).maybePop(),
            semanticLabel: context.l10n.back,
            child: SizedBox(
              width: 52,
              height: 48,
              child: Icon(Icons.chevron_left_rounded, size: 28, color: c.fg),
            ),
          ),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.fg,
              ),
            ),
          ),
          Semantics(
            label: title,
            toggled: value,
            child: EchoSwitch(
              value: value,
              onChanged: enabled ? onChanged : null,
              activeColor: settingsAccent(context),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}
