import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/bit_perfect.dart';
import '../../design/choice_sheet.dart';
import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/echo_switch.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../library/track.dart';
import '../settings/equalizer_presets.dart';
import '../settings/output_info.dart';
import '../settings/local_audio_capabilities.dart';
import '../settings/pcm_upsampling.dart';
import '../settings/settings_controller.dart';
import '../settings/usb_diagnostics_sheet.dart';
import 'player_controller.dart';
import 'player_options.dart';
import 'player_sheet.dart';
import 'scrapbook_controls.dart';
import 'signal_path.dart';
import 'signal_spectrum.dart';
import '../../l10n/localization.dart';

/// 从播放器、设置和投送目标收集当前曲目的信号链输入。
SignalInputs signalInputsOf(
  BuildContext context,
  PlayerOptions? options,
  Track track,
) {
  final player = PlayerScope.of(context);
  final s = SettingsScope.of(context);
  final output = OutputInfo.of(context);
  final native = player.isNative && player.nativeState.trackId == track.id
      ? player.nativeState
      : null;
  final target = options?.target;
  final quality = switch (native?.sourceMimeType) {
    'audio/alac' || 'audio/x-alac' => const AudioQuality.lossless('ALAC'),
    'audio/x-wavpack' => const AudioQuality.lossless('WavPack'),
    _ => track.quality,
  };
  return SignalInputs(
    quality: quality,
    sampleRateHz: native?.sourceSampleRateHz ?? track.sampleRateHz,
    decoderName: player.isNative ? native?.decoderName : 'FFmpeg',
    origin: switch (track.id) {
      _ when native?.linkSourceKey != null => SignalOrigin.pcLibrary,
      _ when PluginSourceMedia.isPluginTrack(track.id) => SignalOrigin.plugin,
      _ when track.id.startsWith('radio:') => SignalOrigin.radio,
      _ when track.id.startsWith('podcast:') => SignalOrigin.podcast,
      _ when track.id.startsWith('cloud:') => SignalOrigin.mediaServer,
      _ => SignalOrigin.localFile,
    },
    output: output,
    effects: signalEffects(
      s,
      context.l10n,
      speed: player.speed,
      pcmEffectsApplied:
          !isIosAudioHost || output.dspState == LocalPcmDspState.processing,
    ),
    effectsBypassed: output.direct,
    effectsFailed: s.dspFailed,
    casting: target == null || target.isLocal ? null : target,
  );
}

String currentSignalDetail(BuildContext context) {
  final l = context.l10n;
  final player = PlayerScope.of(context);
  if (player.track == null) return l.notPlaying;
  final target = PlayerOptionsScope.maybeOf(context)?.target;
  if (target != null && !target.isLocal) {
    return '${target.name} · ${l.streaming}';
  }
  final output = OutputInfo.of(context);
  if (output.pcmUpsampling case final rate? when output.upsampled) {
    return '${output.device} · ${sampleRateKhz(rate.sourceRateHz)} → '
        '${formatSampleRate(rate.outputRateHz)} · ${rate.factor}×';
  }
  return [
    output.device,
    if (!player.playing) l.paused else output.mode,
    if (player.playing &&
        (output.sampleRateHz != null || output.dsdRateHz != null))
      output.format,
  ].join(' · ');
}

Future<void> openCurrentSignalPath(BuildContext context) =>
    showSignalPath(context, PlayerOptionsScope.maybeOf(context));

Color _accent(BuildContext context) =>
    EchoColors.of(context).tintInk(CoverTint.of(context));

const _tabular = [FontFeature.tabularFigures()];

/// 进度条下方、两个时间之间的小标签：结论 + 格式，点开信号路径。
class SignalTag extends StatelessWidget {
  const SignalTag({
    super.key,
    required this.options,
    required this.track,
    required this.onTap,
    this.sleeve = false,
    this.ticket = false,
  });
  final PlayerOptions options;
  final Track track;
  final VoidCallback onTap;
  final bool sleeve;

  /// 「手帐拼贴」：写在打孔票根上。
  final bool ticket;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final inputs = signalInputsOf(context, options, track);
    final verdict = signalVerdict(inputs);
    if (sleeve) {
      final quality = inputs.quality;
      final bits = quality.tier == QualityTier.hiRes
          ? int.tryParse(quality.spec.split('/').first)
          : null;
      final labels = [
        if (quality.tier == QualityTier.dsd)
          quality.spec
        else if (quality.codec.isNotEmpty)
          quality.codec,
        if (quality.tier != QualityTier.dsd && (inputs.sampleRateHz ?? 0) > 0)
          formatSampleRate(inputs.sampleRateHz!),
        if (bits != null) '${bits}bit',
        if (track.channelCount case final channels? when channels > 0)
          channels == 1 ? 'Mono' : '${channels}CH',
      ];
      return Pressable(
        scale: .92,
        semanticLabel: context.l10n.openSignalPath,
        onTap: onTap,
        child: Text(
          labels.isEmpty ? verdict.label(context.l10n) : labels.join('  /  '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            height: 16 / 11,
            letterSpacing: 1.4,
            color: c.fg,
          ),
        ),
      );
    }
    final format = verdict == SignalVerdict.upsampled
        ? formatSampleRate(inputs.output.pcmUpsampling!.outputRateHz)
        : trackFormat(inputs.quality);
    if (ticket) {
      return Pressable(
        scale: .92,
        semanticLabel: context.l10n.openSignalPath,
        onTap: onTap,
        child: ScrapbookTicket(
          verdict: verdict.label(context.l10n),
          format: format,
        ),
      );
    }
    const style = TextStyle(
      fontSize: 11,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: .2,
      fontFeatures: _tabular,
    );
    if (verdict == SignalVerdict.bitPerfect) {
      return Pressable(
        scale: .94,
        semanticLabel: context.l10n.openSignalPath,
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, box) {
            // 横屏分栏和超长曲目优先保证直通标识清晰可读。
            final showFormat =
                box.maxWidth >= MediaQuery.textScalerOf(context).scale(11) * 14;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BitPerfectBadge(),
                    if (format case final f? when showFormat && f.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 7),
                        child: Text(
                          f,
                          style: style.copyWith(
                            color: c.fg2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }
    return Pressable(
      scale: .92,
      semanticLabel: context.l10n.openSignalPath,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: verdict.label(context.l10n),
                style: style.copyWith(
                  color: verdict.pure || verdict == SignalVerdict.upsampled
                      ? _accent(context)
                      : c.fg2,
                ),
              ),
              if (format case final f?)
                TextSpan(
                  text: '  $f',
                  style: style.copyWith(color: c.fg3),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showSignalPath(BuildContext context, PlayerOptions? options) {
  Widget content(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    if (track == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
        child: Text(context.l10n.notPlaying),
      );
    }
    final inputs = signalInputsOf(context, options, track);
    final local = inputs.casting == null;
    final preview =
        !player.isNative && const bool.fromEnvironment('ECHO_PREVIEW');
    final android =
        player.isNative &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    // 直通（Bit-Perfect / DSD）或设备不支持 PCM 处理时没有 DSP 输出，不显示频谱。
    final hasDsp =
        !inputs.output.direct &&
        inputs.output.dspState != LocalPcmDspState.unavailable;
    return SignalPathView(
      path: buildSignalPath(inputs, context.l10n),
      spectrum: local && hasDsp && (android || preview)
          ? SignalSpectrum(
              playing: player.playing,
              direct: inputs.output.direct,
              preview: preview,
              sourceKey: (
                track.id,
                player.nativeState.audioRouteKey,
                player.audioOutput,
              ),
            )
          : null,
      controls: !local
          ? null
          : isIosAudioHost
          ? const _IosOutputControls()
          : const _OutputControls(),
    );
  }

  return showPlayerSheet<void>(
    context,
    title: context.l10n.signalPath,
    // 默认只占六成屏高，其余环节和开关在抽屉内下翻查看。
    heightFactor: .6,
    subtitleBuilder: (context) {
      final track = PlayerScope.of(context).track;
      return track == null
          ? null
          : [track.title, track.artist].where((e) => e.isNotEmpty).join(' · ');
    },
    builder: (context) => options == null
        ? content(context)
        : ListenableBuilder(
            listenable: options,
            builder: (context, _) => content(context),
          ),
  );
}

/// 信号路径抽屉的内容：首尾对照（中间写结论）、逐级环节（点开看细节）和输出开关。
/// 全部直接铺在抽屉上，不再叠底色卡片；层级只靠字重、明暗和细线。
class SignalPathView extends StatefulWidget {
  const SignalPathView({
    super.key,
    required this.path,
    this.spectrum,
    this.controls,
  });
  final SignalPath path;
  final Widget? spectrum;
  final Widget? controls;

  @override
  State<SignalPathView> createState() => _SignalPathViewState();
}

class _SignalPathViewState extends State<SignalPathView> {
  SignalStageKind? _open;

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final stages = path.stages;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Endpoints(path: path),
          const _Divider(),
          if (widget.spectrum case final spectrum?) ...[
            spectrum,
            const _Divider(),
          ],
          for (var i = 0; i < stages.length; i++)
            _StageRow(
              stage: stages[i],
              verdict: path.verdict,
              above: i == 0 ? null : stages[i - 1].integrity,
              below: i == stages.length - 1 ? null : stages[i].integrity,
              open: _open == stages[i].kind,
              onTap: stages[i].facts.isEmpty
                  ? null
                  : () => setState(
                      () => _open = _open == stages[i].kind
                          ? null
                          : stages[i].kind,
                    ),
            ),
          if (widget.controls case final controls?) ...[
            const _Divider(),
            controls,
          ],
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
    child: Container(height: 1, color: EchoColors.of(context).line),
  );
}

/// 只有当前输出确认为 Bit-Perfect 时，未改写的节点才使用金色。
Color _integrityInk(
  BuildContext context,
  SignalIntegrity integrity,
  SignalVerdict verdict,
) {
  final c = EchoColors.of(context);
  return switch (integrity) {
    SignalIntegrity.intact when verdict == SignalVerdict.bitPerfect =>
      BitPerfectBadge.accent(context),
    SignalIntegrity.intact => _accent(context),
    SignalIntegrity.altered => c.fg,
    SignalIntegrity.unknown => c.fg2,
  };
}

/// 顶部一行对照：左边文件格式，右边输出端上报的格式，箭头上写结论。
class _Endpoints extends StatelessWidget {
  const _Endpoints({required this.path});
  final SignalPath path;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = _integrityInk(context, path.integrity, path.verdict);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      child: Row(
        children: [
          Expanded(child: _End(end: path.source, alignEnd: false)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (path.verdict == SignalVerdict.bitPerfect)
                  const BitPerfectBadge(fontSize: 13)
                else
                  AnimatedDefaultTextStyle(
                    duration: Motion.of(context, Motion.medium),
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      fontWeight: FontWeight.w700,
                      color: path.verdict.pure ? ink : c.fg,
                    ),
                    child: Text(path.verdict.label(context.l10n), maxLines: 1),
                  ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 8,
                  width: 72,
                  child: CustomPaint(
                    painter: _ArrowPainter(
                      color: ink,
                      dashed: path.integrity == SignalIntegrity.unknown,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _End(end: path.output, alignEnd: true)),
        ],
      ),
    );
  }
}

class _End extends StatelessWidget {
  const _End({required this.end, required this.alignEnd});
  final SignalEnd end;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(
            end.value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 22,
              height: 28 / 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -.3,
              color: end.value == '—' ? c.fg2 : c.fg,
              fontFeatures: _tabular,
            ),
          ),
        ),
        Text(
          end.detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: alignEnd ? TextAlign.end : TextAlign.start,
          style: TextStyle(fontSize: 12.5, height: 17 / 12.5, color: c.fg2),
        ),
      ],
    );
  }
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter({required this.color, required this.dashed});
  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final y = size.height / 2;
    final end = size.width - 1;
    if (dashed) {
      for (var x = 1.0; x < end - 4; x += 6) {
        canvas.drawLine(
          Offset(x, y),
          Offset((x + 2.5).clamp(0, end), y),
          paint,
        );
      }
    } else {
      canvas.drawLine(Offset(1, y), Offset(end, y), paint);
    }
    canvas.drawPath(
      Path()
        ..moveTo(end - 4, y - 3.5)
        ..lineTo(end, y)
        ..lineTo(end - 4, y + 3.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ArrowPainter old) =>
      old.color != color || old.dashed != dashed;
}

/// 竖线和节点。上半段沿用上一环节的状态，下半段用本环节的状态；
/// 节点是实心小圆点，改写了采样的环节画成空心圆，旁路的环节淡显。
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.above,
    required this.below,
    required this.aboveDashed,
    required this.belowDashed,
    required this.dot,
    required this.hollow,
    required this.center,
  });
  final Color? above, below;
  final bool aboveDashed, belowDashed, hollow;
  final Color dot;
  final double center;

  static const _radius = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    void segment(Color color, double from, double to, bool dashed) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      if (!dashed) {
        canvas.drawLine(Offset(x, from), Offset(x, to), paint);
        return;
      }
      for (var y = from + 1; y < to - 1; y += 5) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, (y + 2).clamp(from, to)),
          paint,
        );
      }
    }

    const gap = _radius + 4;
    if (above case final color?) {
      segment(color, 0, center - gap, aboveDashed);
    }
    if (below case final color?) {
      segment(color, center + gap, size.height, belowDashed);
    }
    canvas.drawCircle(
      Offset(x, center),
      hollow ? _radius - .75 : _radius,
      Paint()
        ..color = dot
        ..style = hollow ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.above != above ||
      old.below != below ||
      old.aboveDashed != aboveDashed ||
      old.belowDashed != belowDashed ||
      old.dot != dot ||
      old.hollow != hollow;
}

/// 一个环节一行：名称、说明，右侧是该环节输出的格式。
class _StageRow extends StatelessWidget {
  const _StageRow({
    required this.stage,
    required this.verdict,
    required this.above,
    required this.below,
    required this.open,
    required this.onTap,
  });
  final SignalStage stage;
  final SignalVerdict verdict;
  final SignalIntegrity? above, below;
  final bool open;
  final VoidCallback? onTap;

  static const _rail = 12.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildRow);

  Widget _buildRow(BuildContext context, BoxConstraints constraints) {
    final c = EchoColors.of(context);
    final dim = stage.mark == SignalMark.bypassed;
    Color ink(SignalIntegrity integrity) =>
        _integrityInk(context, integrity, verdict);
    final duration = Motion.of(context, Motion.medium);
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    // 平板侧栏、分屏和窄屏均按抽屉实际宽度排版。
    final compact = constraints.maxWidth < 370 * scale.clamp(1, 2);
    final rowHeight = compact ? 14 + 39 * scale : 42.0;
    final title = Text(
      stage.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: dim ? c.fg3 : c.fg,
      ),
    );
    final value = Text(
      stage.value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13, color: dim ? c.fg3 : c.fg2),
    );
    final line = SizedBox(
      height: rowHeight,
      child: Row(
        children: [
          if (compact)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [title, value],
              ),
            )
          else ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 116),
              child: title,
            ),
            const SizedBox(width: 10),
            Expanded(child: value),
          ],
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              stage.format,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: dim ? c.fg3 : c.fg,
                fontFeatures: _tabular,
              ),
            ),
          ),
          SizedBox(
            width: 20,
            child: onTap == null
                ? null
                : Align(
                    alignment: Alignment.centerRight,
                    child: AnimatedRotation(
                      turns: open ? .5 : 0,
                      duration: duration,
                      curve: Motion.emphasized,
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 16,
                        color: c.fg2,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _rail,
              child: CustomPaint(
                painter: _RailPainter(
                  above: above == null ? null : ink(above!),
                  below: below == null ? null : ink(below!),
                  aboveDashed: above == SignalIntegrity.unknown,
                  belowDashed: below == SignalIntegrity.unknown,
                  dot: dim ? c.fg3 : ink(stage.integrity),
                  hollow: stage.mark == SignalMark.changes,
                  center: rowHeight / 2,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  line,
                  AnimatedSize(
                    duration: duration,
                    curve: Motion.emphasized,
                    alignment: Alignment.topCenter,
                    child: open
                        ? _Facts(facts: stage.facts)
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      expanded: open,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: row,
      ),
    );
  }
}

/// 点开后的细节：标签次级色、数值前景色，直接列在环节名下面。
class _Facts extends StatelessWidget {
  const _Facts({required this.facts});
  final List<SignalFact> facts;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 20),
      child: Column(
        children: [
          for (final f in facts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  if (f.icon case final icon?) ...[
                    Icon(icon, size: 15, color: f.muted ? c.fg3 : c.fg2),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    f.label,
                    style: TextStyle(
                      fontSize: 13,
                      color: f.muted ? c.fg3 : c.fg2,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      f.value,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: f.muted ? c.fg3 : c.fg,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _IosOutputControls extends StatelessWidget {
  const _IosOutputControls();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = SettingsScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
          child: Text(iosDspDetail(l, OutputInfo.of(context))),
        ),
        SignalControlRow(
          icon: Icons.equalizer_rounded,
          title: l.equalizer,
          status: settings.flag('eqOn')
              ? activeEqualizerLabel(settings, l)
              : null,
          value: settings.flag('eqOn'),
          onChanged: (value) => settings.set('eqOn', value),
        ),
      ],
    );
  }
}

/// 本机播放时信号路径下方的开关：USB 独占、Bit-Perfect 和均衡器。
class _OutputControls extends StatelessWidget {
  const _OutputControls();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = SettingsScope.of(context);
    final player = PlayerScope.of(context);
    final output = OutputInfo.of(context);
    final exclusive = player.isNative
        ? player.exclusive
        : s.flag('usbExclusive');
    final bitPerfect = s.flag('bitPerfect');
    final eqOn = s.flag('eqOn');
    return SignalControlCard(
      error: player.errorLabel(l10n),
      children: [
        SignalControlRow(
          icon: Icons.usb_rounded,
          title: l10n.usbExclusive,
          status: exclusive && player.isNative
              ? player.outputLabel(l10n)
              : null,
          value: exclusive,
          onChanged: (v) => player.isNative
              ? player.setExclusive(v)
              : s.set('usbExclusive', v),
        ),
        if (exclusive &&
            player.isNative &&
            defaultTargetPlatform == TargetPlatform.android &&
            !kIsWeb)
          SignalControlRow(
            icon: Icons.monitor_heart_outlined,
            title: l10n.usbDiagnostics,
            onTap: () => showUsbDiagnostics(context),
          ),
        if (output.needsPermission)
          SignalControlRow(
            icon: Icons.lock_open_rounded,
            title: l10n.grantUsbAccess,
            onTap: player.requestUsbAccess,
          ),
        if (exclusive)
          SignalControlRow(
            icon: Icons.verified_outlined,
            title: 'Bit-Perfect',
            value: bitPerfect,
            activeColor: BitPerfectBadge.accent(context),
            onChanged: (v) => s.set('bitPerfect', v),
          ),
        if (exclusive && supportsPcmUpsampling)
          SignalControlRow(
            icon: Icons.waves_rounded,
            title: l10n.pcmUpsampling,
            status: pcmUpsamplingStatus(l10n, s, output),
            onTap: () async {
              final picked = await showChoiceSheet(
                context,
                title: l10n.pcmUpsampling,
                options: pcmUpsamplingChoices(l10n),
                selected: s.pcmUpsampling.name,
                optionLabel: (id) => pcmUpsamplingLabel(
                  l10n,
                  LocalPcmUpsamplingMode.values.byName(id),
                ),
                note: l10n.pcmUpsamplingNote,
              );
              if (context.mounted && picked != null) {
                s.set(pcmUpsamplingKey, picked);
              }
            },
          ),
        if (exclusive &&
            supportsPcmUpsampling &&
            s.pcmUpsampling != LocalPcmUpsamplingMode.off)
          SignalControlRow(
            icon: Icons.graphic_eq_rounded,
            title: l10n.pcmReconstruction,
            status: pcmReconstructionLabel(l10n, s.pcmReconstruction),
            onTap: () async {
              final picked = await showChoiceSheet(
                context,
                title: l10n.pcmReconstruction,
                options: pcmReconstructionChoices(l10n),
                selected: s.pcmReconstruction.name,
                optionLabel: (id) => pcmReconstructionLabel(
                  l10n,
                  LocalPcmReconstruction.values.byName(id),
                ),
                note: l10n.pcmReconstructionNote,
              );
              if (context.mounted && picked != null) {
                s.set(pcmReconstructionKey, picked);
              }
            },
          ),
        if (exclusive &&
            supportsPcmUpsampling &&
            s.pcmUpsampling != LocalPcmUpsamplingMode.off)
          SignalControlRow(
            icon: Icons.tune_rounded,
            title: l10n.pcmVoicing,
            status: pcmVoicingLabel(l10n, s.pcmVoicing),
            onTap: () => showChoiceSheet(
              context,
              title: l10n.pcmVoicing,
              options: pcmVoicingChoices(l10n),
              selected: s.pcmVoicing.name,
              optionLabel: (id) =>
                  pcmVoicingLabel(l10n, LocalPcmVoicing.values.byName(id)),
              note: l10n.pcmVoicingNote,
              onAudition: (id) => s.set(pcmVoicingKey, id),
            ),
          ),
        if (!exclusive || !bitPerfect)
          SignalControlRow(
            icon: Icons.equalizer_rounded,
            title: l10n.equalizer,
            status: eqOn ? activeEqualizerLabel(s, l10n) : null,
            value: eqOn,
            onChanged: (v) => s.set('eqOn', v),
          ),
      ],
    );
  }
}

/// 输出开关：直接排在抽屉上，没有底色卡片和行间分隔线。
class SignalControlCard extends StatelessWidget {
  const SignalControlCard({super.key, required this.children, this.error});
  final List<Widget> children;
  final String? error;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ...children,
      if (error case final e?)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
          child: Text(
            e,
            style: TextStyle(
              fontSize: 12.5,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
    ],
  );
}

/// 一行开关：图标、标题、可选的状态文字，右侧小号开关或箭头。
class SignalControlRow extends StatelessWidget {
  const SignalControlRow({
    super.key,
    required this.icon,
    required this.title,
    this.status,
    this.value,
    this.activeColor,
    this.onChanged,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String? status;
  final bool? value;
  final Color? activeColor;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final row = SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: value == true ? activeColor ?? c.fg2 : c.fg2,
            ),
            const SizedBox(width: 14),
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: c.fg,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                status ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 13, color: c.fg2),
              ),
            ),
            const SizedBox(width: 12),
            if (value case final v?)
              EchoSwitch(
                value: v,
                activeColor: activeColor ?? c.fg,
                onChanged: onChanged,
                compact: true,
              )
            else
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg2),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Pressable(semanticLabel: title, onTap: onTap, child: row);
  }
}
