import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/glass.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'settings_catalog.dart';

/// 交给系统打开外部网址；打不开时复制网址并提示。
Future<void> openWebLink(BuildContext context, String url) async {
  if (await const ExternalLinks().open(url)) return;
  if (context.mounted) await copyWebLink(context, url, opened: false);
}

/// 复制网址。剪贴板不可用时，直接把网址显示在提示里。
Future<void> copyWebLink(
  BuildContext context,
  String url, {
  bool opened = true,
}) async {
  final l10n = context.l10n;
  var copied = true;
  try {
    await Clipboard.setData(ClipboardData(text: url));
  } on PlatformException {
    copied = false;
  }
  if (!context.mounted) return;
  showEchoToast(
    context,
    !copied
        ? url
        : opened
        ? l10n.linkCopied
        : l10n.linkOpenFailed,
  );
}

/// 一排等宽的外链格子：图标在上、名称在下。点按打开，长按复制网址。
class LinkTiles extends StatelessWidget {
  const LinkTiles({super.key, required this.links});
  final List<WebLinkSetting> links;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          for (final (i, link) in links.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Pressable(
                scale: .95,
                semanticLabel: link.label,
                onTap: () => openWebLink(context, link.url),
                onLongPress: () => copyWebLink(context, link.url),
                child: GlassCard(
                  radius: 20,
                  height: 80,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          link.icon ?? Icons.north_east_rounded,
                          size: 22,
                          color: c.fg,
                        ),
                        const SizedBox(height: 9),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            link.tile ?? link.label,
                            maxLines: 1,
                            // 固定行框：中文与拉丁字母的名称落在同一条基线上。
                            strutStyle: const StrutStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              forceStrutHeight: true,
                            ),
                            style: TextStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              color: c.fg2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
