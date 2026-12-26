import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';
import '../settings/parametric_equalizer.dart';
import 'package:echo_platform/echo_platform.dart'
    show AppUpdates, PlaybackParametricBand;
import '../../design/text_switch.dart';
import '../settings/settings_controller.dart';
import '../settings/local_audio_capabilities.dart';
import '../settings/settings_rows.dart' show settingsAccent;
import '../settings/settings_section.dart' show Reveal;
import 'eq_controls.dart';
import 'eq_graph.dart';
import 'eq_files_sheet.dart';
import '../settings/portable_equalizer_presets.dart';
import 'eq_motion.dart';
import 'eq_preset_row.dart';
import 'eq_preset_sheet.dart';
import 'eq_readout.dart';
import 'peq_filter_editor.dart';
import 'peq_graph.dart';
import 'peq_text_sheet.dart';
import '../../design/page_surface.dart';
import '../../design/glass.dart';

/// 均衡器页：图示与参数两种模式。图示是可直接拖动的十段曲线和预设库；
/// 参数是实际频响上可拖的滤波器圆点。两种模式共用前级增益和按住对比。
///
/// 设置存档持有增益、预设与滤波器；本页只持有曲线动画、选中和正在拖的频段。
class EqualizerPage extends StatefulWidget {
  const EqualizerPage({super.key});

  @override
  State<EqualizerPage> createState() => _EqualizerPageState();
}

class _EqualizerPageState extends State<EqualizerPage>
    with SingleTickerProviderStateMixin {
  late final _motion = EqCurveMotion(this);
  int? _active;
  bool _touched = false;
  bool _entered = false;
  SettingsController? _settings;

  /// 参数模式下选中的滤波器和正在拖的滤波器。
  int? _peqSelected, _peqDrag;
  bool _peqTouched = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = SettingsScope.read(context);
    _motion.reduced = Motion.reduced(context);
  }

  @override
  void dispose() {
    // 离开页面时不能停在「按住对比」状态。
    _settings?.eqAuditionBypass = false;
    _motion.dispose();
    super.dispose();
  }

  static bool _effectsOff(SettingsController s) => localDspBypassed(s);

  void _enable(SettingsController s) {
    if (s.flag('haptics')) EchoHaptics.lightImpact(context);
    s.set('eqOn', true);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final pad = MediaQuery.paddingOf(context);
    final on = s.flag('eqOn');
    final bypassed = _effectsOff(s);
    final holding = s.eqAuditionBypass;
    final usable = on && !bypassed;
    final parametric = s.flag('peqEnabled');
    final bands = peqBandsOf(s);
    final gains = eqGains(s);
    final preamp = s.number('eqPreamp');
    final portable = activePortableEq(s);

    _motion
      ..setTarget(holding ? List.filled(gains.length, 0.0) : gains)
      ..setLit(usable && !holding);
    if (!_entered) {
      _entered = true;
      // 进页时曲线从平线弹起。
      _motion.riseFromFlat();
    }

    // 削波按两种模式实际叠加的频响算：相邻频段一起提升会高过单段增益。
    final peak = parametric ? peqPeakBoost(bands) : eqResponsePeak(gains);
    final net = peak + preamp;
    final meta = !usable
        ? Text(
            bypassed ? l10n.inactive : l10n.eqOffState,
            style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
          )
        : Row(
            children: [
              AnimatedDefaultTextStyle(
                duration: Motion.of(context, Motion.medium),
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  color: net > .25 ? _warn(c) : c.fg3,
                ),
                child: Text(
                  net > .25
                      ? l10n.eqPeakClipping(formatGain(net))
                      : l10n.eqPeak(formatGain(net < 0 ? 0 : net)),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                l10n.eqPreampMeta(formatGain(preamp)),
                style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
              ),
            ],
          );

    final mode = parametric
        ? _parametric(context, s, bands, meta, usable, on, bypassed, holding)
        : _graphic(context, s, gains, meta, usable, on, bypassed);

    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          _Header(
            title: l10n.equalizer,
            value: on,
            enabled: !bypassed,
            onChanged: (v) => s.set('eqOn', v),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: pad.bottom + 24),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              children: [
                if (AppUpdates.isAndroid)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => showEqFiles(context),
                        icon: const Icon(Icons.folder_open_outlined),
                        label: Text(l10n.eqPresetFiles),
                      ),
                    ),
                  ),
                if (portable != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ListTile(
                      title: Text(portable['name'] as String),
                      subtitle: Text(l10n.eqImportedActive),
                      trailing: TextButton(
                        onPressed: () => s.set(portableEqActive, ''),
                        child: Text(l10n.eqUseEditor),
                      ),
                    ),
                  ),
                // 进页时各块依次上浮淡入。
                for (final (i, w) in <Widget>[
                  Reveal(
                    visible: bypassed,
                    child: _BypassNotice(
                      text: l10n.effectsBypassedNotice,
                      action: l10n.disableBitPerfect,
                      onAction: () => s.set('bitPerfect', false),
                    ),
                  ),
                  if (portable == null) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        24 - TextSwitch.inset,
                        2,
                        24,
                        0,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextSwitch(
                          segments: [
                            (l10n.eqModeGraphic, null),
                            (l10n.eqModeParametric, null),
                          ],
                          index: parametric ? 1 : 0,
                          onChanged: (i) {
                            if (s.flag('haptics')) {
                              EchoHaptics.selectionClick(context);
                            }
                            setEqParametric(s, i == 1);
                          },
                        ),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.medium),
                      switchInCurve: Motion.emphasized,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topCenter,
                        fit: StackFit.passthrough,
                        children: [...previous, ?current],
                      ),
                      child: KeyedSubtree(
                        key: ValueKey(parametric),
                        child: mode,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _Dim(
                      on: usable,
                      child: GlassCard(
                        margin: const EdgeInsets.symmetric(horizontal: 16),
                        radius: 20,
                        child: Column(
                          children: [
                            EqPreampRow(
                              value: preamp,
                              peak: peak,
                              onChanged: (v) => s.set('eqPreamp', v),
                            ),
                            Divider(height: 1, thickness: 1, color: c.line),
                            EqCompareRow(
                              holding: holding,
                              enabled: usable,
                              onHold: (v) => s.eqAuditionBypass = v && usable,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 10, 32, 0),
                      child: Text(
                        l10n.avoidClipping,
                        style: TextStyle(
                          fontSize: 12,
                          height: 18 / 12,
                          color: c.fg3,
                        ),
                      ),
                    ),
                  ],
                ].indexed)
                  StaggerIn(order: i, child: w),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 图示均衡：十段曲线、当前预设与预设库。
  Widget _graphic(
    BuildContext context,
    SettingsController s,
    List<double> gains,
    Widget meta,
    bool usable,
    bool on,
    bool bypassed,
  ) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final preset = s.text('eqPreset');
    final base = s.text('eqBase');
    final current = eqPresetById(s, preset);
    final subtitle = preset == eqCustom
        ? l10n.eqBasedOn(equalizerPresetLabel(l10n, base))
        : current == null
        ? ''
        : '${equalizerCategoryLabel(l10n, current.category)} · '
              '${equalizerPresetDetail(l10n, preset)}';
    final recent = [
      for (final id in eqRecent(s))
        if (id != preset && eqPresetById(s, id) != null)
          (id, equalizerPresetLabel(l10n, id)),
    ].take(4).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: EqReadout(
            live: _active != null,
            idleKicker: l10n.eqCurrentCurve,
            idleTitle: equalizerPresetLabel(l10n, preset),
            idleMeta: meta,
            liveKicker: _active == null
                ? ''
                : l10n.eqBandReadout(
                    eqBandLabel(eqBands[_active!]),
                    _zone(l10n, _active!),
                  ),
            liveGain: _active == null ? 0 : gains[_active!],
            liveValue: _active == null ? '' : formatGainNumber(gains[_active!]),
            liveMeta: l10n.eqLiveHint,
          ),
        ),
        Stack(
          children: [
            AnimatedOpacity(
              opacity: usable ? 1 : .55,
              duration: Motion.of(context, Motion.medium),
              child: EqGraph(
                motion: _motion,
                gains: gains,
                enabled: usable,
                haptics: s.flag('haptics'),
                onBand: (i, g) => setEqBand(s, i, g),
                onDisabledTouch: bypassed ? null : () => _enable(s),
                onActive: (i) => setState(() {
                  _active = i;
                  if (i != null) _touched = true;
                }),
              ),
            ),
            _GraphHint(
              text: on ? l10n.eqDragHint : l10n.eqTapToEnable,
              visible: (!on && !bypassed) || (usable && !_touched),
              color: c.fg3,
            ),
          ],
        ),
        _Section(
          title: l10n.preset,
          actions: [
            (l10n.restoreFlat, usable ? () => resetEqualizer(s) : null),
          ],
        ),
        _Dim(
          on: usable,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: EqPresetCard(
              motion: _motion,
              title: equalizerPresetLabel(l10n, preset),
              subtitle: subtitle,
              recent: recent,
              showSave: preset == eqCustom,
              onOpenLibrary: () =>
                  showEqPresetLibrary(context, motion: _motion),
              onPick: (id) => applyEqPreset(s, id),
              onSave: () => showEqSavePreset(context),
            ),
          ),
        ),
      ],
    );
  }

  /// 参数均衡：实际频响、可拖的滤波器圆点和选中滤波器的数值。
  Widget _parametric(
    BuildContext context,
    SettingsController s,
    List<PlaybackParametricBand> bands,
    Widget meta,
    bool usable,
    bool on,
    bool bypassed,
    bool holding,
  ) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final haptics = s.flag('haptics');
    final sel = bands.isEmpty
        ? null
        : (_peqSelected ?? 0).clamp(0, bands.length - 1);
    final drag = _peqDrag != null && _peqDrag! < bands.length
        ? bands[_peqDrag!]
        : null;
    void put(int i, PlaybackParametricBand b) =>
        setPeqBands(s, [...bands]..[i] = b);
    final hint = !on && !bypassed
        ? l10n.eqTapToEnable
        : bands.isEmpty
        ? l10n.peqTapToAdd
        : l10n.peqDragHint;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: EqReadout(
            live: drag != null,
            idleKicker: l10n.eqCurrentCurve,
            idleTitle: l10n.peqFilterCount(bands.length),
            idleMeta: meta,
            liveKicker: drag == null
                ? ''
                : '${peqTypeLabel(l10n, drag.type)} · '
                      '${formatHz(drag.frequencyHz)}',
            liveGain: drag?.gainDb ?? 0,
            liveValue: drag == null ? '' : formatGainNumber(drag.gainDb),
            liveMeta: drag == null ? '' : 'Q ${drag.q.toStringAsFixed(2)}',
          ),
        ),
        Stack(
          children: [
            AnimatedOpacity(
              opacity: usable ? 1 : .55,
              duration: Motion.of(context, Motion.medium),
              child: PeqGraph(
                bands: bands,
                selected: sel,
                enabled: usable,
                flat: holding,
                haptics: haptics,
                onSelect: (i) => setState(() {
                  _peqSelected = i;
                  _peqTouched = true;
                }),
                onChanged: put,
                onAdd: (b) {
                  setPeqBands(s, [...bands, b]);
                  setState(() {
                    _peqSelected = bands.length;
                    _peqTouched = true;
                  });
                },
                onDrag: (i) => setState(() => _peqDrag = i),
                onDisabledTouch: bypassed ? null : () => _enable(s),
              ),
            ),
            _GraphHint(
              text: hint,
              visible:
                  (!on && !bypassed) ||
                  (usable && (bands.isEmpty || !_peqTouched)),
              color: c.fg3,
            ),
          ],
        ),
        _Section(
          title: l10n.peqFilters,
          actions: [
            (
              l10n.peqEditText,
              bypassed ? null : () => showPeqTextSheet(context, s),
            ),
            if (bands.isNotEmpty)
              (
                l10n.peqClear,
                usable
                    ? () {
                        setPeqBands(s, const []);
                        setState(() => _peqSelected = null);
                      }
                    : null,
              ),
          ],
        ),
        if (sel != null) ...[
          _Dim(
            on: usable,
            child: GlassCard(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              radius: 20,
              child: PeqFilterEditor(
                band: bands[sel],
                haptics: haptics,
                onChanged: (b) => put(sel, b),
                onDelete: () {
                  setPeqBands(s, [...bands]..removeAt(sel));
                  setState(() => _peqSelected = sel > 0 ? sel - 1 : 0);
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 10, 32, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.peqScrubHint,
                style: TextStyle(fontSize: 12, height: 18 / 12, color: c.fg3),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static Color _warn(EchoColors c) =>
      c.isDark ? const Color(0xFFFF9F6B) : const Color(0xFFC2551F);

  static String _zone(AppLocalizations l10n, int band) => switch (band) {
    0 => l10n.eqZoneSubBass,
    1 || 2 => l10n.eqZoneBass,
    3 => l10n.eqZoneLowMid,
    4 || 5 => l10n.eqZoneMid,
    6 => l10n.eqZoneUpperMid,
    7 => l10n.eqZonePresence,
    8 => l10n.eqZoneBrilliance,
    _ => l10n.eqZoneAir,
  };
}

/// 图下方的一行操作提示，用过之后淡出。
class _GraphHint extends StatelessWidget {
  const _GraphHint({
    required this.text,
    required this.visible,
    required this.color,
  });
  final String text;
  final bool visible;
  final Color color;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 34,
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.of(context, Motion.slow),
        curve: Motion.emphasized,
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: color),
        ),
      ),
    ),
  );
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

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.actions});
  final String title;

  /// 右侧的文字操作；回调为空时变淡且不响应。
  final List<(String, VoidCallback?)> actions;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: TextStyle(fontSize: 13, color: c.fg2)),
          ),
          for (final (i, (label, onTap)) in actions.indexed) ...[
            if (i > 0) const SizedBox(width: 18),
            Pressable(
              scale: .9,
              onTap: onTap,
              semanticLabel: label,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: onTap == null ? c.fg3.withValues(alpha: .5) : c.fg3,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 均衡器关闭或被旁路时，下面的控件变淡且不可点。
class _Dim extends StatelessWidget {
  const _Dim({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !on,
    child: AnimatedOpacity(
      opacity: on ? 1 : .35,
      duration: Motion.of(context, Motion.medium),
      curve: Motion.emphasized,
      child: child,
    ),
  );
}

class _BypassNotice extends StatelessWidget {
  const _BypassNotice({
    required this.text,
    required this.action,
    required this.onAction,
  });
  final String text, action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      radius: 16,
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: c.fg2)),
          ),
          Pressable(
            scale: .92,
            onTap: onAction,
            semanticLabel: action,
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surfaceHigh,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Text(action, style: TextStyle(fontSize: 12, color: c.fg)),
            ),
          ),
        ],
      ),
    );
  }
}
