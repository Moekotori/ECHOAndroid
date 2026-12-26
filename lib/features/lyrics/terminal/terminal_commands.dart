import 'package:material_ui/material_ui.dart';

import '../../../design/echo_haptics.dart';
import '../../../design/motion.dart';
import 'terminal_chrome.dart';
import 'terminal_tone.dart';

/// 输入框里能执行的一条斜杠命令，对应播放页的一个入口。
@immutable
class TerminalCommand {
  const TerminalCommand(this.name, this.summary, this.run, {this.value});

  /// 例如 `/queue`。
  final String name;
  final String summary;

  /// 右侧显示的当前状态，例如 `repeat all`、`off`。
  final String? value;
  final VoidCallback run;
}

/// 命令面板：从输入框上方展开，逐行打出；点一条执行并收起，点外面收起。
class TerminalPalette extends StatelessWidget {
  const TerminalPalette({
    super.key,
    required this.commands,
    required this.tone,
    required this.em,
    required this.onPick,
    required this.onDismiss,
  });

  final List<TerminalCommand> commands;
  final TerminalTone tone;
  final double em;
  final ValueChanged<TerminalCommand> onPick;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    final nameWidth =
        em *
        .62 *
        (commands.fold(0, (n, c) => c.name.length > n ? c.name.length : n) + 2);
    return Container(
      padding: EdgeInsets.symmetric(vertical: em * .5),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: .18),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(em * .9, 0, em * .4, em * .2),
            child: Row(
              children: [
                Expanded(child: termText('Commands', em * .78, t.muted)),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDismiss,
                  child: Padding(
                    padding: EdgeInsets.all(em * .4),
                    child: termText('esc', em * .72, t.muted),
                  ),
                ),
              ],
            ),
          ),
          for (final (i, c) in commands.indexed)
            TerminalBoot(
              order: i,
              child: _Row(
                command: c,
                tone: t,
                em: em,
                nameWidth: nameWidth,
                onTap: () {
                  EchoHaptics.selectionClick(context);
                  onPick(c);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatefulWidget {
  const _Row({
    required this.command,
    required this.tone,
    required this.em,
    required this.nameWidth,
    required this.onTap,
  });

  final TerminalCommand command;
  final TerminalTone tone;
  final double em, nameWidth;
  final VoidCallback onTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tone, em = widget.em, c = widget.command;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 90)),
        color: _down ? t.accent.withValues(alpha: .12) : null,
        padding: EdgeInsets.symmetric(horizontal: em * .9, vertical: em * .5),
        child: Row(
          children: [
            SizedBox(
              width: widget.nameWidth,
              child: termText(
                c.name,
                em * .9,
                t.accent,
                weight: FontWeight.w600,
              ),
            ),
            Expanded(child: termText(c.summary, em * .82, t.text)),
            if (c.value case final v?) ...[
              SizedBox(width: em * .5),
              termText(v, em * .76, t.muted),
            ],
          ],
        ),
      ),
    );
  }
}
