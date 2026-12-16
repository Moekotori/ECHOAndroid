import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/page_surface.dart';
import '../../l10n/localization.dart';
import 'podcast_page.dart';
import 'radio_page.dart';

/// 单独推入的电台页（首页侧边菜单进入）：标题栏带返回和添加电台。
/// 互联页里的电台标签直接嵌 [RadioPage]，标题栏由互联页提供。
class RadioScreen extends StatefulWidget {
  const RadioScreen({super.key, required this.library});
  final BroadcastLibrary library;

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  final _page = GlobalKey<RadioPageState>();

  @override
  Widget build(BuildContext context) => BroadcastScreen(
    title: context.l10n.radio,
    addLabel: context.l10n.addStation,
    onAdd: () => _page.currentState?.add(),
    child: RadioPage(key: _page, library: widget.library),
  );
}

/// 单独推入的播客页（首页侧边菜单进入）：标题栏带返回和订阅。
class PodcastScreen extends StatefulWidget {
  const PodcastScreen({super.key, required this.library});
  final BroadcastLibrary library;

  @override
  State<PodcastScreen> createState() => _PodcastScreenState();
}

class _PodcastScreenState extends State<PodcastScreen> {
  final _page = GlobalKey<PodcastPageState>();

  @override
  Widget build(BuildContext context) => BroadcastScreen(
    title: context.l10n.podcasts,
    addLabel: context.l10n.subscribeToPodcast,
    onAdd: () => _page.currentState?.add(),
    child: PodcastPage(key: _page, library: widget.library),
  );
}

/// 与互联页同样的标题栏：左返回、居中标题、右添加（可无）；下面是自带滚动的页面。
class BroadcastScreen extends StatelessWidget {
  const BroadcastScreen({
    super.key,
    required this.title,
    required this.child,
    this.addLabel,
    this.onAdd,
  });

  final String title;
  final String? addLabel;
  final VoidCallback? onAdd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return PageSurface(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.only(top: top),
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    EchoIconButton(
                      icon: Icons.chevron_left_rounded,
                      iconSize: 32,
                      label: context.l10n.back,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: c.fg,
                        ),
                      ),
                    ),
                    if (onAdd case final add?)
                      EchoIconButton(
                        icon: Icons.add_rounded,
                        label: addLabel ?? context.l10n.add,
                        onTap: add,
                      )
                    else
                      const SizedBox(width: 40),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
