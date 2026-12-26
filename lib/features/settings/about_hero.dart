import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_wordmark.dart';
import '../../design/echo_wordmark_touch.dart';
import '../../design/motion.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';

/// 关于页头图：居中的 ECHO 字标、一句介绍和版本号。
///
/// 进入页面时字母依次描出，随后声波从 O 漾开。字标可以按：按住的字母沉下去，
/// 横着滑过像琴键，松手留下回声。正在播放时声波由内向外轻轻起伏，暂停后停在常态。
/// 长按版本号复制，方便反馈问题。
class AboutHero extends StatefulWidget {
  const AboutHero({
    super.key,
    required this.accent,
    this.playing = false,
    this.haptics = true,
  });

  /// 声波的颜色，跟随设置里的强调色。
  final Color accent;

  /// 是否正在播放。
  final bool playing;

  /// 按字标时是否给触感，跟随设置里的「触感反馈」。
  final bool haptics;

  @override
  State<AboutHero> createState() => _AboutHeroState();
}

class _AboutHeroState extends State<AboutHero> with TickerProviderStateMixin {
  static const _height = 46.0;

  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  );
  // 前一小段留给页面推入，之后描字母，O 快画完时声波出发。
  late final _trace = CurvedAnimation(
    parent: _c,
    curve: const Interval(.14, .72),
  );
  late final _waves = CurvedAnimation(
    parent: _c,
    curve: const Interval(.48, 1),
  );
  // 介绍和版本号在字母描完后浮现一次。
  late final _text = CurvedAnimation(
    parent: _c,
    curve: const Interval(.56, .82, curve: Curves.easeOutCubic),
  );
  // 播放时的起伏：亮点走完后留一段安静，再来下一次。
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  bool _started = false;
  bool _intro = true;
  bool _pulsing = false;

  /// 入场结束后才开始起伏；停下时先把这一轮走完，不在亮着的时候截断。
  void _syncPulse() {
    final run = widget.playing && !_intro && !Motion.reduced(context);
    if (run == _pulsing) return;
    _pulsing = run;
    if (run) {
      // 从当前位置接着走：收尾途中又开始播放时不会跳一下。
      _pulse.repeat();
    } else {
      _pulse.forward().whenComplete(() {
        if (mounted && !_pulsing) _pulse.value = 0;
      });
    }
  }

  @override
  void didUpdateWidget(AboutHero old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) _syncPulse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _started = true;
      _c.value = 1;
      _intro = false;
      _pulsing = false;
      _pulse.reset();
    } else if (_started) {
      _syncPulse();
    } else {
      _started = true;
      _c.duration = Motion.of(context, const Duration(milliseconds: 1900));
      _c.forward().whenComplete(() {
        if (!mounted) return;
        setState(() => _intro = false);
        _syncPulse();
      });
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _trace.dispose();
    _waves.dispose();
    _pulse.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    const version = String.fromEnvironment(
      'FLUTTER_BUILD_NAME',
      defaultValue: '—',
    );
    const build = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
    const full = build == '' ? version : '$version ($build)';
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.aboutTagline,
          textAlign: TextAlign.center,
          style: TextStyle(color: c.fg2, fontSize: 15, height: 22 / 15),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () async {
            try {
              await Clipboard.setData(const ClipboardData(text: full));
            } on PlatformException {
              return;
            }
            if (context.mounted) showEchoToast(context, l10n.versionCopied);
          },
          child: Semantics(
            label: '${l10n.version} $full',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text.rich(
                TextSpan(
                  text: '${l10n.version} $version',
                  children: [
                    if (build != '')
                      TextSpan(
                        text: '  $build',
                        style: TextStyle(
                          color: c.fg3.withValues(alpha: c.fg3.a * .7),
                        ),
                      ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: c.fg3,
                  fontSize: 13,
                  height: 18 / 13,
                  letterSpacing: .2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
      child: Column(
        children: [
          TouchableWordmark(
            color: c.fg,
            waveColor: widget.accent,
            height: _height,
            trace: _trace,
            reveal: _waves,
            pulse: _pulse,
            // 左侧补上声波的宽度，让四个字母落在正中。
            padding: EdgeInsets.fromLTRB(
              EchoWordmark.tailFor(_height),
              12,
              0,
              12,
            ),
            enabled: !_intro,
            haptics: widget.haptics,
          ),
          const SizedBox(height: 14),
          _intro
              ? FadeTransition(
                  opacity: _text,
                  child: SlideTransition(
                    position: _text.drive(
                      Tween(begin: const Offset(0, .18), end: Offset.zero),
                    ),
                    child: details,
                  ),
                )
              : details,
        ],
      ),
    );
  }
}
