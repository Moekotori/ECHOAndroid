import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';
import '../../design/motion.dart';
import '../../design/swap.dart';

enum _Phase {
  idle,
  checking,
  current,
  available,
  downloading,
  ready,
  permission,
  unsupported,
  checkFailed,
  downloadFailed,
  verificationFailed,
  installFailed,
}

/// Shares one check, download and verified APK between startup and Settings.
class AppUpdateHost extends StatefulWidget {
  const AppUpdateHost({
    super.key,
    required this.navigator,
    required this.platform,
    required this.autoEnabled,
    this.source,
    required this.child,
  });
  final GlobalKey<NavigatorState> navigator;
  final AppUpdates? platform;
  final bool Function() autoEnabled;

  /// The update source chosen in Settings, read at each check and download.
  final String Function()? source;
  final Widget child;

  /// Checks the selected source after any active check finishes. A download
  /// already in progress keeps its source.
  static void recheck(BuildContext context) {
    final host = context.findAncestorStateOfType<_AppUpdateHostState>();
    if (host == null || host._phase.value == _Phase.downloading) {
      return;
    }
    host._manualRequested = true;
    host._checkSelectedSource();
  }

  @override
  State<AppUpdateHost> createState() => _AppUpdateHostState();
}

class _AppUpdateHostState extends State<AppUpdateHost> {
  final _phase = ValueNotifier(_Phase.idle);
  final _progress = ValueNotifier(0);
  AppRelease? _release;
  Future<void>? _checking;
  bool _dialogOpen = false;
  bool _manualRequested = false;
  bool _installing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          widget.platform == null ||
          !widget.autoEnabled() ||
          _manualRequested) {
        return;
      }
      await _check(manual: false);
      if (mounted &&
          widget.autoEnabled() &&
          !_manualRequested &&
          _phase.value == _Phase.available) {
        await _show();
      }
    });
  }

  Future<void> _check({required bool manual}) =>
      _checking ??= _read(manual).whenComplete(() => _checking = null);

  Future<void> _checkSelectedSource() async {
    final source = widget.source?.call();
    if (_checking case final pending?) await pending;
    if (mounted && _checking == null && widget.source?.call() == source) {
      await _check(manual: true);
    }
  }

  Future<void> _read(bool manual) async {
    _release = null;
    _phase.value = _Phase.checking;
    try {
      if (widget.platform == null) {
        _phase.value = _Phase.unsupported;
        return;
      }
      _release = await widget.platform!.check(
        manual: manual,
        source: widget.source?.call(),
      );

      if (mounted) {
        _phase.value = _release != null
            ? _Phase.available
            : manual
            ? _Phase.current
            : _Phase.idle;
      }
    } on PlatformException catch (e) {
      if (mounted) {
        _phase.value = !manual
            ? _Phase.idle
            : e.code == 'unsupported'
            ? _Phase.unsupported
            : _Phase.checkFailed;
      }
    } on Exception {
      if (mounted) _phase.value = manual ? _Phase.checkFailed : _Phase.idle;
    }
  }

  Future<void> _download() async {
    if (_phase.value == _Phase.downloading) return;
    _progress.value = 0;
    _phase.value = _Phase.downloading;
    try {
      await widget.platform!.download((percent) {
        if (mounted) _progress.value = percent;
      }, source: widget.source?.call());
      if (mounted) _phase.value = _Phase.ready;
    } on PlatformException catch (e) {
      if (mounted) {
        _phase.value = e.code == 'verification'
            ? _Phase.verificationFailed
            : _Phase.downloadFailed;
      }
    } on Exception {
      if (mounted) _phase.value = _Phase.downloadFailed;
    }
  }

  Future<void> _install() async {
    if (_installing) return;
    _installing = true;
    try {
      final opened = await widget.platform!.install();
      if (mounted) _phase.value = opened ? _Phase.ready : _Phase.permission;
    } on Exception {
      if (mounted) _phase.value = _Phase.installFailed;
    } finally {
      _installing = false;
    }
  }

  Future<void> _show() async {
    final anchor = widget.navigator.currentState?.overlay?.context;
    if (_dialogOpen || anchor == null) return;
    _dialogOpen = true;
    try {
      await showEchoDialog<void>(
        context: anchor,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.softwareUpdate),
          scrollable: true,
          content: const AppUpdatePanel(),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.updateDismiss),
            ),
          ],
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// What an update surface shows for the shared check, download and install.
@immutable
class AppUpdateStatus {
  const AppUpdateStatus({
    required this.message,
    this.release,
    this.actionLabel,
    this.onAction,
    this.checking = false,
    this.progress,
  });

  /// Version and size of the offered release, when there is one.
  final String? release;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool checking;

  /// Download percentage; non-null only while downloading.
  final ValueListenable<int>? progress;
}

/// Rebuilds [builder] as the host's update operation moves on. The About page
/// and the startup prompt observe the same native operation through it.
class AppUpdateBuilder extends StatelessWidget {
  const AppUpdateBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, AppUpdateStatus status) builder;

  @override
  Widget build(BuildContext context) {
    final host = context.findAncestorStateOfType<_AppUpdateHostState>();
    final t = context.l10n;
    if (host == null) {
      return builder(context, AppUpdateStatus(message: t.updateUnsupported));
    }
    return ValueListenableBuilder(
      valueListenable: host._phase,
      builder: (context, phase, _) {
        Future<void> manualCheck() {
          host._manualRequested = true;
          return host._check(manual: true);
        }

        final message = switch (phase) {
          _Phase.idle => '',
          _Phase.checking => t.updateChecking,
          _Phase.current => t.updateCurrent,
          _Phase.available => host._release?.notes ?? '',
          _Phase.downloading => t.updateDownloading,
          _Phase.ready => t.updateReady,
          _Phase.permission => t.updatePermission,
          _Phase.unsupported => t.updateUnsupported,
          _Phase.checkFailed => t.updateCheckFailed,
          _Phase.downloadFailed => t.updateDownloadFailed,
          _Phase.verificationFailed => t.updateVerificationFailed,
          _Phase.installFailed => t.updateInstallFailed,
        };
        final (String, VoidCallback)? action = switch (phase) {
          _Phase.idle || _Phase.current => (t.checkForUpdates, manualCheck),
          _Phase.checkFailed => (t.retry, manualCheck),
          _Phase.available ||
          _Phase.downloadFailed ||
          _Phase.verificationFailed => (t.updateDownload, host._download),
          _Phase.ready ||
          _Phase.permission ||
          _Phase.installFailed => (t.updateInstall, host._install),
          _ => null,
        };
        return builder(
          context,
          AppUpdateStatus(
            release: switch (host._release) {
              final release? =>
                'ECHO ${release.version} · ${(release.size / 1048576).toStringAsFixed(1)} MiB',
              null => null,
            },
            message: message,
            actionLabel: action?.$1,
            onAction: action?.$2,
            checking: phase == _Phase.checking,
            progress: phase == _Phase.downloading ? host._progress : null,
          ),
        );
      },
    );
  }
}

/// Update status as a block of text and a button, for the startup dialog.
class AppUpdatePanel extends StatelessWidget {
  const AppUpdatePanel({super.key});

  @override
  Widget build(BuildContext context) => AppUpdateBuilder(
    builder: (context, status) {
      final release = status.release;
      final progress = status.progress;
      final label = status.actionLabel;
      // 各块按状态展开、收起，说明文字换句时淡入淡出，整块不跳。
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpandReveal(
            open: release != null,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                release ?? '',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          ExpandReveal(
            open: status.message.isNotEmpty,
            child: Semantics(
              liveRegion: true,
              child: Swap(
                resize: true,
                alignment: AlignmentDirectional.topStart,
                child: Text(
                  status.message,
                  key: ValueKey(status.message),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          ),
          ExpandReveal(
            open: progress != null,
            child: progress == null
                ? const SizedBox.shrink()
                : ValueListenableBuilder(
                    valueListenable: progress,
                    builder: (_, percent, _) => Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(end: percent / 100),
                              duration: Motion.of(context, Motion.medium),
                              curve: Curves.easeOutCubic,
                              builder: (_, value, _) =>
                                  LinearProgressIndicator(value: value),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text('$percent%'),
                        ],
                      ),
                    ),
                  ),
          ),
          ExpandReveal(
            open: label != null,
            child: Padding(
              padding: EdgeInsets.only(
                top: status.message.isNotEmpty || release != null ? 12 : 0,
              ),
              child: Swap(
                child: FilledButton(
                  key: ValueKey(label),
                  onPressed: status.onAction,
                  child: Text(label ?? ''),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
