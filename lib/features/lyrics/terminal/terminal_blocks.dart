import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../l10n/localization.dart';

import '../../../design/motion.dart';
import 'terminal_cat.dart';
import 'terminal_chrome.dart';
import 'terminal_tone.dart';
import 'terminal_usage.dart';

/// 终端页的内容块。每块都写成代理会话里的一次工具调用：`● Name (call)`，
/// 下面一行 `⎿ result`，再往下是正文。

typedef TerminalEvent = ({int id, String time, String mark, String message});

/// 曲目信息。只有这里的文字跟随曲目语言，界面其余部分一律英文。
@immutable
class TerminalTrack {
  const TerminalTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.format,
  });

  final String id, title, artist, album;

  /// 例如 `FLAC 24/96`。
  final String? format;
}

/// 信号路径的一句话结论和一行细节，例如 `Bit-Perfect` / `FLAC 24/96 → USB DAC`。
@immutable
class TerminalSignal {
  const TerminalSignal({
    required this.verdict,
    required this.path,
    this.pure = false,
  });

  final String verdict, path;

  /// 未经处理直达设备，结论用成功色。
  final bool pure;
}

class TerminalBlock extends StatelessWidget {
  const TerminalBlock({
    super.key,
    required this.tone,
    required this.em,
    required this.title,
    required this.call,
    required this.result,
    this.dot,
    this.busy,
    this.onTap,
    this.child,
    this.expand = false,
    this.bodyFirst = false,
  });

  final TerminalTone tone;
  final double em;
  final String title, call, result;
  final Color? dot;

  /// 进行中时圆点闪烁，传动效时钟。
  final ValueListenable<double>? busy;
  final VoidCallback? onTap;
  final Widget? child;

  /// 正文填满剩余高度（放在 `Expanded` 里时用）。
  final bool expand;
  final bool bodyFirst;

  /// 标题行加结果行的高度（含 CJK 回退字体的余量），放不下时整块不显示，不截半行。
  static double headHeight(double em) => em * 1.45 + 2 + em * .9 * 1.45 + 4;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    Widget mark = termText('●', em, dot ?? t.ok);
    if (busy case final phase?) {
      mark = ValueListenableBuilder(
        valueListenable: phase,
        builder: (context, p, child) =>
            Opacity(opacity: p % 1.2 < .672 ? 1 : .35, child: child),
        child: termText('●', em, t.muted),
      );
    }
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            mark,
            SizedBox(width: em * .6),
            termText(title, em, t.text, weight: FontWeight.w600),
            Expanded(child: termText(' ($call)', em, t.muted)),
            if (onTap != null) termText('›', em, t.muted),
          ],
        ),
        Padding(
          padding: EdgeInsets.only(left: em * .8, top: 2),
          child: Row(
            children: [
              termText('└', em * .9, t.muted),
              SizedBox(width: em * .6),
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.fast),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, ?current],
                  ),
                  child: termText(
                    result,
                    em * .82,
                    t.muted,
                    key: ValueKey(result),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Column(
      verticalDirection: bodyFirst
          ? VerticalDirection.up
          : VerticalDirection.down,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onTap == null)
          head
        else
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: head,
          ),
        if (child case final body?) expand ? Expanded(child: body) : body,
      ],
    );
  }
}

/// 欢迎框：方块猫、曲目和最近动态，标题压在上边框上。
class TerminalWelcome extends StatelessWidget {
  const TerminalWelcome({
    super.key,
    required this.tone,
    required this.em,
    required this.track,
    required this.mood,
    required this.mode,
    required this.phase,
    required this.pet,
    required this.events,
    required this.onPet,
  });

  final TerminalTone tone;
  final double em;
  final TerminalTrack track;
  final TerminalMood mood;

  /// `word sync`、`line sync`、`text mode` 或 `no lyrics`。
  final String mode;
  final ValueListenable<double> phase;
  final ValueListenable<double?> pet;
  final List<TerminalEvent> events;
  final VoidCallback onPet;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    final frame = t.accent.withValues(alpha: .7);
    final subtitle = [
      if (track.artist.isNotEmpty) track.artist,
      if (track.album.isNotEmpty && track.album != track.title) track.album,
    ].join(' · ');
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          margin: EdgeInsets.only(top: em * .7),
          padding: EdgeInsets.fromLTRB(em, em * 1.1, em, em * .8),
          decoration: BoxDecoration(
            border: Border.all(color: frame),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onPet,
                    child: Semantics(
                      button: true,
                      label: context.l10n.terminalPetCat,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: em * .3),
                        child: TerminalCat(
                          width: em * 5.4,
                          mood: mood,
                          phase: phase,
                          pet: pet,
                          tone: t,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: em),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        termText('Welcome back!', em * .82, t.muted),
                        TerminalTypeText(
                          track.title.isEmpty
                              ? 'Ready when you are'
                              : track.title,
                          style: terminalText(
                            em * 1.15,
                            t.text,
                            weight: FontWeight.w600,
                          ),
                          caret: t.accent,
                          perChar: const Duration(milliseconds: 55),
                        ),
                        termText(
                          subtitle.isEmpty ? 'ECHO · Terminal Code' : subtitle,
                          em * .82,
                          t.muted,
                        ),
                        termText(
                          [mode, ?track.format].join(' · '),
                          em * .72,
                          t.muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(vertical: em * .6),
                child: Container(height: 1, color: frame.withValues(alpha: .5)),
              ),
              termText(
                'Recent activity',
                em * .84,
                t.accent,
                weight: FontWeight.w600,
              ),
              SizedBox(height: em * .2),
              ClipRect(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in events.take(2))
                      TerminalArrive(
                        key: ValueKey(e.id),
                        child: _EventLine(event: e, tone: t, em: em),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          top: 0,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(height: 1, color: frame),
              Padding(
                padding: EdgeInsets.only(left: em * .9),
                child: ColoredBox(
                  color: t.bg,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: em * .45),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: termText(
                            'ECHO Code',
                            em,
                            t.accent,
                            weight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(width: em * .45),
                        termText('mobile', em * .76, t.muted),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EventLine extends StatelessWidget {
  const _EventLine({required this.event, required this.tone, required this.em});
  final TerminalEvent event;
  final TerminalTone tone;
  final double em;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      termText(event.time, em * .76, tone.muted),
      SizedBox(width: em * .55),
      if (event.mark == '✓')
        Icon(Icons.check_rounded, size: em, color: tone.ok)
      else
        termText(
          event.mark,
          em * .76,
          event.mark == '!' ? tone.error : tone.accent,
        ),
      SizedBox(width: em * .55),
      Expanded(child: termText(event.message, em * .8, tone.text)),
    ],
  );
}

/// 接下来要播的曲目，按可用高度能放几行放几行。
class TerminalUpNext extends StatelessWidget {
  const TerminalUpNext({
    super.key,
    required this.tone,
    required this.em,
    required this.tracks,
    required this.mode,
    required this.onOpen,
  });

  final TerminalTone tone;
  final double em;
  final List<TerminalTrack> tracks;
  final String mode;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    final rowH = MediaQuery.textScalerOf(context).scale(em * .86) * 1.45 + 2;
    return TerminalBlock(
      tone: t,
      em: em,
      title: 'Queue',
      call: mode,
      dot: tracks.isEmpty ? t.muted : t.ok,
      result: tracks.isEmpty
          ? 'Nothing queued after this track'
          : '${tracks.length} up next',
      onTap: onOpen,
      expand: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final fit = box.maxHeight.isFinite
              ? ((box.maxHeight - em * .4) / rowH).floor().clamp(0, 8)
              : 3;
          final shown = tracks.take(fit).toList();
          return Padding(
            padding: EdgeInsets.only(left: em * 2.4, top: em * .4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, track) in shown.indexed)
                  TerminalArrive(
                    key: ValueKey('${track.id}#$i'),
                    child: SizedBox(
                      height: rowH,
                      child: Row(
                        children: [
                          termText(
                            (i + 1).toString().padLeft(2, '0'),
                            em * .76,
                            i == 0 ? t.accent : t.muted,
                          ),
                          SizedBox(width: em * .7),
                          Flexible(
                            child: termText(
                              track.title,
                              em * .86,
                              i == 0 ? t.text : t.future,
                            ),
                          ),
                          if (track.artist.isNotEmpty)
                            Flexible(
                              child: termText(
                                '  ${track.artist}',
                                em * .76,
                                t.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 信号路径一行概要，点开详细的信号路径。
class TerminalSignalBlock extends StatelessWidget {
  const TerminalSignalBlock({
    super.key,
    required this.tone,
    required this.em,
    required this.signal,
    required this.sleep,
    required this.onOpen,
  });

  final TerminalTone tone;
  final double em;
  final TerminalSignal signal;

  /// 睡眠定时剩余分钟，0 为未开。
  final int sleep;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => TerminalBlock(
    tone: tone,
    em: em,
    title: 'Signal',
    call: signal.verdict,
    dot: signal.pure ? tone.ok : tone.accent,
    result: sleep > 0 ? '${signal.path} · sleep ${sleep}m' : signal.path,
    onTap: onOpen,
  );
}

/// `/cost`：本次会话「花了」多少，全是模拟。
class TerminalCostBlock extends StatelessWidget {
  const TerminalCostBlock({
    super.key,
    required this.tone,
    required this.em,
    required this.usage,
    required this.onClose,
  });

  final TerminalTone tone;
  final double em;
  final TerminalUsage usage;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = tone, u = usage;
    Widget line(String label, String value) => Row(
      children: [
        SizedBox(width: em * 11, child: termText(label, em * .8, t.muted)),
        Expanded(child: termText(value, em * .8, t.text)),
      ],
    );
    return TerminalBlock(
      tone: t,
      em: em,
      title: 'Cost',
      call: '/cost',
      result: 'Session total ${dollars(u.cost)} · tap to close',
      onTap: onClose,
      child: Padding(
        padding: EdgeInsets.only(left: em * 2.4, top: em * .4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            line('Duration (wall):', spanText(u.wall)),
            line(
              'Duration (audio):',
              spanText(Duration(milliseconds: u.listenedMs)),
            ),
            line('Auto-compactions:', '${u.compactions}'),
            line(
              '${TerminalUsage.model}:',
              '${shortCount(u.input)} in · ${shortCount(u.output)} out',
            ),
            line('Cache read:', shortCount(u.cache)),
            termText(
              'simulated · no real tokens were spent',
              em * .72,
              t.muted,
            ),
          ],
        ),
      ),
    );
  }
}

/// 没有歌词时的正文：一排随播放起伏的方块，暂停时静止。纯装饰，不代表电平。
class TerminalIdleBars extends StatelessWidget {
  const TerminalIdleBars({
    super.key,
    required this.tone,
    required this.em,
    required this.phase,
    required this.message,
  });

  final TerminalTone tone;
  final double em;
  final ValueListenable<double> phase;
  final String message;

  static const _levels = ' ▁▂▃▄▅▆▇';

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: em * 2.4, top: em * .6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ValueListenableBuilder(
          valueListenable: phase,
          builder: (context, p, _) {
            final b = StringBuffer();
            for (var i = 0; i < 18; i++) {
              final v =
                  .5 +
                  .3 * math.sin(p * 2.1 + i * .7) +
                  .2 * math.sin(p * 3.3 - i * 1.3);
              b.write(_levels[(v * (_levels.length - 1)).round().clamp(1, 7)]);
            }
            return termText(
              b.toString(),
              em * 1.3,
              tone.accent.withValues(alpha: .7),
            );
          },
        ),
        SizedBox(height: em * .4),
        termText(message, em * .86, tone.muted, maxLines: 2),
      ],
    ),
  );
}
