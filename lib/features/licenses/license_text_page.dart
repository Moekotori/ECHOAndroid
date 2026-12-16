import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_scaffold.dart';
import 'license_catalog.dart';

/// 一个组件的许可全文：标题下是许可证标识和源码链接，正文按段落懒加载。
class LicenseTextPage extends StatefulWidget {
  const LicenseTextPage({super.key, required this.component});
  final LicensedComponent component;

  @override
  State<LicenseTextPage> createState() => _LicenseTextPageState();
}

class _LicenseTextPageState extends State<LicenseTextPage> {
  /// 已解析的段落；null 是两份许可之间的分隔。
  final _paragraphs = <LicenseParagraph?>[];
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  /// 长文本（例如整份 LGPL）的分段放到帧间空档做，不卡住页面推入。
  Future<void> _parse() async {
    for (final (i, entry) in widget.component.entries.indexed) {
      final paragraphs = await SchedulerBinding.instance.scheduleTask(
        () => entry.paragraphs.toList(),
        Priority.animation,
        debugLabel: 'License',
      );
      if (!mounted) return;
      setState(() {
        if (i > 0) _paragraphs.add(null);
        _paragraphs.addAll(paragraphs);
      });
    }
    if (mounted) setState(() => _done = true);
  }

  Future<void> _openSource(String url) async {
    if (await const ExternalLinks().open(url)) return;
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on PlatformException {
      copied = false;
    }
    if (!mounted) return;
    showEchoToast(context, copied ? context.l10n.linkOpenFailed : url);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final component = widget.component;
    return LargeTitleScaffold(
      title: component.name,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        if (component.license != null || component.source != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
              child: Row(
                children: [
                  if (component.license case final license?)
                    Expanded(
                      child: Text(
                        license,
                        style: TextStyle(
                          fontSize: 14,
                          height: 20 / 14,
                          color: c.fg2,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (component.source case final source?)
                    Pressable(
                      scale: .94,
                      semanticLabel: l10n.licenseSource,
                      onTap: () => _openSource(source),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              l10n.licenseSource,
                              style: TextStyle(
                                fontSize: 14,
                                height: 20 / 14,
                                color: c.fg,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.north_east_rounded,
                              size: 15,
                              color: c.fg3,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.builder(
            itemCount: _paragraphs.length + (_done ? 0 : 1),
            itemBuilder: (context, i) {
              if (i == _paragraphs.length) {
                return Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: c.fg3,
                      ),
                    ),
                  ),
                );
              }
              final paragraph = _paragraphs[i];
              if (paragraph == null) {
                return Container(
                  height: .5,
                  margin: const EdgeInsets.symmetric(vertical: 20),
                  color: c.hair,
                );
              }
              final centered =
                  paragraph.indent == LicenseParagraph.centeredIndent;
              return Padding(
                padding: EdgeInsetsDirectional.only(
                  start: centered ? 0 : 14.0 * paragraph.indent,
                  bottom: 12,
                ),
                child: Text(
                  paragraph.text,
                  textAlign: centered ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    fontSize: 13,
                    height: 20 / 13,
                    fontWeight: centered ? FontWeight.w600 : FontWeight.w400,
                    color: centered ? c.fg : c.fg2,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
