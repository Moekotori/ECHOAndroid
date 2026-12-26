import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/library_overview_source.dart';
import '../library/scan_status.dart';
import '../library/scan_access_prompt.dart';
import 'settings_rows.dart';
import 'settings_section.dart';

/// 设置「曲库」顶部的总览：曲目数、专辑与艺人、总时长、占用空间、格式构成，
/// 以及上次扫描时间和「扫描」。扫描时底行显示进度，结束后重读数字。
class LibraryOverviewCard extends StatefulWidget {
  const LibraryOverviewCard({super.key});

  @override
  State<LibraryOverviewCard> createState() => _LibraryOverviewCardState();
}

class _LibraryOverviewCardState extends State<LibraryOverviewCard> {
  LibraryOverviewSource? _source;
  StreamSubscription<LocalScanSnapshot>? _progress;
  LibraryOverview? _data;
  LocalScanSnapshot? _scan;
  bool _starting = false, _denied = false;
  bool? _needsAudioSettings;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = LibraryOverviewScope.maybeOf(context);
    if (identical(source, _source)) return;
    _source?.removeListener(_read);
    _source = source;
    _denied = false;
    _scan = null;
    _data = null;
    _progress?.cancel();
    _progress = null;
    if (source == null) return;
    source.addListener(_read);
    _progress = source.scanProgress.listen((scan) {
      if (!mounted || !identical(source, _source)) return;
      setState(() {
        _scan = scan;
        if (!scan.automatic && (scan.isScanning || scan.isFinished)) {
          _denied = false;
        }
      });
      if (scan.isFinished) unawaited(_read());
    }, onError: (Object _) {});
    unawaited(_read());
    unawaited(_restoreScan(source));
  }

  Future<void> _read() async {
    final source = _source;
    if (source == null) return;
    final request = ++_request;
    try {
      final data = await source.read();
      if (mounted && request == _request && identical(source, _source)) {
        setState(() => _data = data);
      }
    } on Exception {
      // 读不到就保持占位，不打断设置页。
    }
  }

  Future<void> _restoreScan(LibraryOverviewSource source) async {
    try {
      final scan = await source.latestScan();
      if (mounted && identical(source, _source) && _scan == null) {
        setState(() => _scan = scan);
      }
    } on Exception {
      // 同上。
    }
  }

  Future<void> _cancel(String id) async {
    final source = _source;
    if (source == null || _scan?.id != id || _scan?.isScanning != true) return;
    try {
      await source.cancelScan(id);
    } on Exception {
      if (mounted && identical(source, _source)) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  Future<void> _rescan() async {
    final source = _source;
    if (source == null || _starting) return;
    setState(() {
      _starting = true;
      _denied = false;
    });
    final l10n = context.l10n;
    try {
      if (!await source.rescan() && mounted && identical(source, _source)) {
        if (source is DeviceLibraryOverview) {
          final needsSettings = await const AppPermissions()
              .audioNeedsSettingsAfterDenial();
          if (mounted && identical(source, _source)) {
            _needsAudioSettings = needsSettings;
            _denied = _scan?.isScanning != true;
          }
        } else {
          showEchoToast(context, l10n.scanPermissionNeeded);
        }
      }
    } on Exception {
      if (mounted) showEchoToast(context, l10n.scanFailed);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _source?.removeListener(_read);
    _progress?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_source == null) return const SizedBox.shrink();
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final numbers = NumberFormat.decimalPattern(l10n.intlLocale);
    final data = _data;
    final scanning = _scan?.isScanning ?? false;
    final hours = data?.duration.inHours ?? 0;
    final meta = data == null
        ? ''
        : [
            l10n.libraryAlbumTotal(data.albums),
            l10n.historyArtistsStat(data.artists),
            hours > 0
                ? l10n.durationHours(hours)
                : l10n.durationMinutes(data.duration.inMinutes),
          ].join(' · ');
    final scan = _scan;
    final cancelId = scanning && scan?.automatic != true ? scan?.id : null;
    final status = switch (scan) {
      final value? when value.isScanning => scanProgressLabel(l10n, value),
      LocalScanSnapshot(phase: LocalScanPhase.cancelled) => l10n.scanCancelled,
      final value? when value.folderErrors.isNotEmpty =>
        l10n.scanFoldersIncomplete(value.folderErrors.length),
      final value?
          when value.errorCode != null || value.phase == LocalScanPhase.error =>
        scanFailureLabel(l10n, value.errorCode),
      LocalScanSnapshot(partialPlaylists: true) => l10n.scanDiscoveryPartial,
      _ => switch (data?.lastScan) {
        final at? => l10n.libraryLastScanAt(
          DateFormat.MMMd(l10n.intlLocale).add_Hm().format(at),
        ),
        null when scan?.phase == LocalScanPhase.completed => l10n.scanDone,
        null when data != null => l10n.libraryNeverScanned,
        null => '',
      },
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: SettingsCard(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              data == null ? '—' : numbers.format(data.tracks),
                              style: TextStyle(
                                fontSize: 40,
                                height: 1.1,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -1,
                                color: c.fg,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l10n.libraryOverviewTracks,
                          style: TextStyle(fontSize: 15, color: c.fg2),
                        ),
                      ],
                    ),
                    if (data != null && data.bytes > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          _formatBytes(data.bytes, numbers),
                          style: TextStyle(
                            fontSize: 15,
                            color: c.fg2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  meta,
                  style: TextStyle(fontSize: 13, height: 18 / 13, color: c.fg2),
                ),
                if (data != null && data.tracks > 0) ...[
                  const SizedBox(height: 18),
                  _QualityMix(data: data),
                ],
              ],
            ),
          ),
          SettingRowFrame(
            first: false,
            inset: 20,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
              child: _denied && _source is DeviceLibraryOverview
                  ? ScanAccessPrompt(
                      library: (_source as DeviceLibraryOverview).library,
                      needsSettings: _needsAudioSettings,
                      retry: _rescan,
                      onFolderAdded: _source!.changed,
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: Motion.of(context, Motion.fast),
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [...previous, ?current],
                            ),
                            child: Text(
                              status,
                              key: ValueKey(scanning),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 18 / 13,
                                color: c.fg2,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          height: 32,
                          child: cancelId != null
                              ? SettingsSmallButton(
                                  label: l10n.cancel,
                                  onTap: () => _cancel(cancelId),
                                )
                              : SettingsSmallButton(
                                  label: _starting ? l10n.loading : l10n.rescan,
                                  onTap:
                                      _starting ||
                                          (scanning && scan?.automatic != true)
                                      ? null
                                      : _rescan,
                                ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes, NumberFormat numbers) {
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) {
    final value = bytes / gb;
    return '${value >= 100 ? numbers.format(value.round()) : value.toStringAsFixed(1)} GB';
  }
  return '${numbers.format((bytes / mb).round())} MB';
}

/// 格式构成：一条分段细条，下面一行图例。只用前景色的深浅，不额外着色。
class _QualityMix extends StatelessWidget {
  const _QualityMix({required this.data});
  final LibraryOverview data;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final parts = [
      ('DSD', data.dsd, 1.0),
      ('Hi-Res', data.hiRes, .72),
      (l10n.lossless, data.lossless, .38),
      (l10n.lossy, data.lossy, .14),
    ].where((p) => p.$2 > 0).toList();
    final total = parts.fold(0, (sum, p) => sum + p.$2);
    if (total == 0) return const SizedBox.shrink();
    String percent(int n) {
      final p = n * 100 / total;
      return p > 0 && p < 1 ? '<1%' : '${p.round()}%';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 6,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, (_, n, alpha)) in parts.indexed) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    flex: n,
                    child: ColoredBox(color: c.fg.withValues(alpha: alpha)),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final (label, n, alpha) in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c.fg.withValues(alpha: alpha),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$label ${percent(n)}',
                    style: TextStyle(
                      fontSize: 12,
                      height: 16 / 12,
                      color: c.fg2,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
