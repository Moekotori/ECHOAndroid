import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/glass.dart';
import '../../design/pressable.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_widgets.dart';
import '../connect/hub/hub_widgets.dart';
import '../navidrome/navidrome_page.dart';
import 'cloud_connection_sheet.dart';
import 'cloud_directory_page.dart';
import '../../design/echo_dialog.dart';

class CloudSourcesPane extends StatefulWidget {
  const CloudSourcesPane({super.key, required this.library, this.navidrome});
  final CloudLibrary library;
  final NavidromeLibrary? navidrome;

  @override
  State<CloudSourcesPane> createState() => _CloudSourcesPaneState();
}

class _CloudSourcesPaneState extends State<CloudSourcesPane> {
  late Future<CloudSources> _sources = widget.library.sources();
  bool _busy = false;

  void _reload() {
    final sources = widget.library.sources();
    setState(() {
      _sources = sources;
    });
  }

  Future<void> _add(CloudProvider provider, {CloudSource? source}) async {
    if (_busy) return;
    if (provider.passwordForm) {
      final saved = await showCloudConnectionSheet(
        context,
        widget.library,
        provider,
        source: source,
        navidrome: provider == CloudProvider.navidrome
            ? widget.navidrome
            : null,
      );
      if (mounted && saved == true) _reload();
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.library.connect(provider);
      if (mounted) _reload();
    } catch (error) {
      if (mounted &&
          !(error is PlatformException && error.code == 'cancelled')) {
        showEchoToast(context, cloudError(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(CloudSource source) async {
    if (_busy) return;
    final confirm = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          source.provider == CloudProvider.navidrome
              ? context.l10n.navidromeRemoveSource
              : context.l10n.cloudRemoveSource,
        ),
        content: Text(
          source.provider == CloudProvider.navidrome
              ? context.l10n.navidromeRemoveSourceDetail
              : context.l10n.cloudRemoveSourceDetail,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.remove),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() => _busy = true);
    try {
      await widget.library.remove(source);
      if (mounted) _reload();
    } catch (error) {
      if (mounted) showEchoToast(context, cloudError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(CloudSource source) async {
    final navidrome = source.provider == CloudProvider.navidrome
        ? widget.navidrome
        : null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => navidrome == null
            ? CloudDirectoryPage(library: widget.library, source: source)
            : NavidromePage(library: navidrome, source: source),
      ),
    );
    if (mounted && navidrome != null) _reload();
  }

  /// 已添加来源的副标题：类型加账号或路径，名字本身就是类型时不重复。
  String? _subtitle(CloudSource source) {
    final label = source.provider.label;
    if (source.provider.mediaServer && source.username.isNotEmpty) {
      return '$label · ${source.username}';
    }
    final path = Uri.tryParse(source.endpoint)?.path ?? '';
    if (path.isNotEmpty && path != '/') return '$label · $path';
    return source.name.isEmpty || source.name == label ? null : label;
  }

  Widget _row(BuildContext context, CloudSource source) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final isNavidrome = source.provider == CloudProvider.navidrome;
    return Semantics(
      key: ValueKey(source.id),
      container: true,
      child: HubRow(
        leading: _SourceMark(source.provider),
        title: source.name.isEmpty ? source.provider.label : source.name,
        subtitle: _subtitle(source),
        onTap: () => _open(source),
        trailing: PopupMenuButton<String>(
          enabled: !_busy,
          icon: Icon(Icons.more_horiz_rounded, size: 22, color: c.fg3),
          tooltip: isNavidrome
              ? l10n.navidromeManageSource
              : l10n.cloudManageSource,
          onSelected: (action) => action == 'remove'
              ? _remove(source)
              : _add(source.provider, source: source),
          itemBuilder: (_) => [
            if (source.provider.passwordForm)
              PopupMenuItem(value: 'edit', child: Text(l10n.cloudUpdateLogin)),
            PopupMenuItem(value: 'remove', child: Text(l10n.remove)),
          ],
        ),
      ),
    );
  }

  /// 点按一个可添加的类型；这台设备不支持的类型说明原因。
  void _pick(CloudSources data, CloudProvider provider) {
    if (data.available.contains(provider)) {
      _add(provider);
      return;
    }
    showEchoToast(
      context,
      provider == CloudProvider.oneDrive
          ? context.l10n.cloudOneDriveSetup
          : context.l10n.cloudGoogleUnavailable,
    );
  }

  /// 添加区：媒体服务器、文件共享、网盘三组，每组一行四格。
  Widget _addCard(BuildContext context, CloudSources data) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final groups = [
      (
        l10n.navidromeServers,
        [
          for (final p in CloudProvider.values)
            if (p.mediaServer && data.available.contains(p)) p,
        ],
      ),
      (
        l10n.parityFileShares,
        [
          for (final p in CloudProvider.values)
            if (p.mounted && data.available.contains(p)) p,
        ],
      ),
      (
        l10n.cloudDrives,
        [
          for (final p in CloudProvider.values)
            if (!p.mediaServer &&
                !p.mounted &&
                (p.usesWebDav ||
                    !data.entries.any((source) => source.provider == p)))
              p,
        ],
      ),
    ];
    return GlassCard(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (title, providers) in groups)
            if (providers.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: c.fg3,
                  ),
                ),
              ),
              for (var i = 0; i < providers.length; i += 4)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var j = i; j < i + 4; j++)
                        Expanded(
                          child: j < providers.length
                              ? _ProviderTile(
                                  provider: providers[j],
                                  enabled:
                                      !_busy &&
                                      data.available.contains(providers[j]),
                                  onTap: _busy
                                      ? null
                                      : () => _pick(data, providers[j]),
                                )
                              : const SizedBox(),
                        ),
                    ],
                  ),
                ),
            ],
          if (_busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: c.fg2,
                backgroundColor: c.hair,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CloudSources>(
    future: _sources,
    builder: (context, snapshot) {
      final l10n = context.l10n;
      final data = snapshot.data;
      final entries = data?.entries ?? const <CloudSource>[];
      // 服务器在前，其次文件共享，最后网盘。
      int rank(CloudSource s) => s.provider.mediaServer
          ? 0
          : s.provider.mounted
          ? 1
          : 2;
      final added = [...entries]..sort((a, b) => rank(a) - rank(b));
      final top = switch (data) {
        _ when snapshot.hasError => HubSection(
          title: l10n.connected,
          top: 12,
          child: BroadcastFeedback(
            key: const ValueKey('error'),
            cloudError(context, snapshot.error),
            onRetry: _reload,
          ),
        ),
        null => const Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
        _ when added.isNotEmpty => HubSection(
          title: l10n.connected,
          top: 12,
          child: HubCard(
            children: [for (final source in added) _row(context, source)],
          ),
        ),
        _ => null,
      };
      // 平板横屏：已连接与添加并排，两栏标题齐平。
      if (top != null && data != null && useTabletLandscape(context)) {
        return Swap(
          alignment: Alignment.topCenter,
          child: LandscapeColumns(
            key: const ValueKey('columns'),
            start: [top],
            end: [
              HubSection(
                title: l10n.add,
                top: 12,
                child: _addCard(context, data),
              ),
            ],
          ),
        );
      }
      return Swap(
        alignment: Alignment.topCenter,
        child: Column(
          key: ValueKey(data == null),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?top,
            if (data != null)
              HubSection(
                title: l10n.add,
                top: top == null ? 12 : 28,
                child: _addCard(context, data),
              ),
          ],
        ),
      );
    },
  );
}

/// 来源类型的单色字母格，与互联页其它行首图标同一灰底。不使用第三方商标图形。
class _SourceMark extends StatelessWidget {
  const _SourceMark(this.provider, {this.size = 38});
  final CloudProvider provider;
  final double size;

  static String _letter(CloudProvider provider) => switch (provider) {
    CloudProvider.navidrome => 'N',
    CloudProvider.jellyfin => 'J',
    CloudProvider.emby => 'E',
    CloudProvider.fnMusic => 'F',
    CloudProvider.smb => 'S',
    CloudProvider.sshfs => 'S',
    CloudProvider.webDav => 'W',
    CloudProvider.alist => 'A',
    CloudProvider.oneDrive => 'O',
    CloudProvider.googleDrive => 'G',
  };

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.fg.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Text(
        _letter(provider),
        style: TextStyle(
          fontSize: size * .42,
          fontWeight: FontWeight.w700,
          color: c.fg,
        ),
      ),
    );
  }
}

/// 添加区的一格：字母格在上，类型名在下。不可用的类型变淡，点按说明原因。
class _ProviderTile extends StatelessWidget {
  const _ProviderTile({
    required this.provider,
    required this.enabled,
    this.onTap,
  });
  final CloudProvider provider;
  final bool enabled;
  final VoidCallback? onTap;

  String get _label =>
      provider == CloudProvider.alist ? 'AList' : provider.label;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      scale: .94,
      semanticLabel: provider.label,
      child: Opacity(
        opacity: enabled ? 1 : .4,
        child: Column(
          children: [
            _SourceMark(provider, size: 46),
            const SizedBox(height: 7),
            Text(
              _label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: c.fg2),
            ),
          ],
        ),
      ),
    );
  }
}
