import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../design/action_sheet.dart';
import '../features/library/library_overview_source.dart';
import '../features/library/track.dart';
import '../l10n/localization.dart';
import 'sample_library.dart';

/// 样例曲库的设置数据：曲目数取样例本机来源，格式比例和平均时长按样例曲目推算，
/// 专辑、艺人和占用空间按常见曲库的比例估一个数。目录和扫描规则存在内存里，
/// 「添加文件夹」可从样例目录中选择，扫描演示一段进度。
class SampleLibraryOverview extends LibraryOverviewSource {
  SampleLibraryOverview(this.library);
  final SampleLibrary library;

  final _progress = StreamController<LocalScanSnapshot>.broadcast();
  var _latest = const LocalScanSnapshot(phase: LocalScanPhase.idle);
  DateTime _lastScan = DateTime.now().subtract(const Duration(hours: 3));

  static const _folderPaths = [
    '/storage/emulated/0/Download',
    '/storage/emulated/0/Podcasts',
    'SD 卡/Live',
  ];

  @override
  late final SampleImportSettings importSettings = SampleImportSettings(
    DateTime.now().subtract(const Duration(hours: 3)),
  );

  @override
  Future<LibraryOverview> read() async {
    final total = SampleLibrary.device.trackCount;
    final sample = library.local;
    int share(QualityTier tier) =>
        sample.where((t) => t.quality.tier == tier).length *
        total ~/
        sample.length;
    final hiRes = share(QualityTier.hiRes);
    final lossy = share(QualityTier.lossy);
    final dsd = share(QualityTier.dsd);
    final lossless = total - hiRes - lossy - dsd;
    final average =
        sample.fold(Duration.zero, (sum, t) => sum + t.duration) ~/
        sample.length;
    const mb = 1024 * 1024;
    return LibraryOverview(
      tracks: total,
      albums: total ~/ 11,
      artists: total ~/ 19,
      duration: average * total,
      bytes:
          lossy * 9 * mb +
          lossless * 32 * mb +
          hiRes * 96 * mb +
          dsd * 210 * mb,
      hiRes: hiRes,
      lossless: lossless,
      lossy: lossy,
      dsd: dsd,
      folders: importSettings.folders.length,
      lastScan: _lastScan,
    );
  }

  @override
  Stream<LocalScanSnapshot> get scanProgress => _progress.stream;

  @override
  Future<LocalScanSnapshot> latestScan() async => _latest;

  @override
  Future<bool> rescan() async {
    _simulateScan(null);
    return true;
  }

  @override
  Future<List<LocalMusicFolder>> folders() async =>
      List.of(importSettings.folders);

  @override
  Future<FolderSelection?> chooseFolder(
    BuildContext context,
    String? expected,
  ) async {
    final original = importSettings.folders
        .where((folder) => folder.id == expected)
        .firstOrNull;
    final paths = original == null
        ? _folderPaths
        : [original.location ?? original.name];
    final path = await showActionSheet<String>(
      context,
      title: context.l10n.chooseFolder,
      rows: [for (final path in paths) (path, Icons.folder_outlined, path)],
    );
    return path == null ? null : importSettings._selectPath(path);
  }

  @override
  Future<void> forgetFolder(String id) async {
    importSettings.folders.removeWhere((f) => f.id == id);
  }

  @override
  Future<void> scanFolder(String id, {bool reread = false}) async =>
      _simulateScan(id);

  int _nextRun = 0;

  @override
  Future<bool> cancelScan(String id) async {
    if (!_latest.isScanning || _latest.id != id) return false;
    _emit(
      LocalScanSnapshot(
        id: id,
        phase: LocalScanPhase.cancelled,
        folderId: _latest.folderId,
        scannedCount: _latest.scannedCount,
      ),
    );
    return true;
  }

  void _simulateScan(String? folderId) {
    if (_latest.isScanning) return;
    final id = 'sample-${++_nextRun}';
    final total = folderId == null ? SampleLibrary.device.trackCount : 186;
    unawaited(() async {
      for (var step = 0; step <= 20; step++) {
        _emit(
          LocalScanSnapshot(
            phase: LocalScanPhase.diffing,
            id: id,
            folderId: folderId,
            scannedCount: total * step ~/ 20,
            totalCount: total,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 90));
        if (!_latest.isScanning || _latest.id != id) return;
      }
      _lastScan = DateTime.now();
      importSettings.markScanned(folderId, _lastScan);
      _emit(
        LocalScanSnapshot(
          phase: LocalScanPhase.completed,
          id: id,
          folderId: folderId,
          scannedCount: total,
          totalCount: total,
        ),
      );
      changed();
    }());
  }

  void _emit(LocalScanSnapshot scan) {
    _latest = scan;
    _progress.add(scan);
  }
}

/// 样例的扫描规则与目录，保存在内存里。
class SampleImportSettings extends LocalImportSettings {
  SampleImportSettings(DateTime scannedAt)
    : folders = [
        LocalMusicFolder(
          id: 'sample-music',
          name: 'Music',
          location: '/storage/emulated/0/Music',
          hasAccess: true,
          lastScanAt: scannedAt,
        ),
        LocalMusicFolder(
          id: 'sample-sd',
          name: 'Hi-Res',
          location: 'SD 卡/Hi-Res',
          hasAccess: true,
          lastScanAt: scannedAt,
        ),
        const LocalMusicFolder(
          id: 'sample-usb',
          name: 'FLAC',
          location: 'USB 存储/FLAC',
          hasAccess: true,
          storageAvailable: false,
        ),
      ];

  final List<LocalMusicFolder> folders;
  var _rules = const ScanRules();
  final _pending = <String, FolderSelection>{};

  @override
  Future<ScanRules> read() async => _rules;

  @override
  Future<void> save(ScanRules rules) async => _rules = rules;

  @override
  Future<String?> chooseExcludedPath() async => 'Music/Recordings';

  FolderSelection _selectPath(String location) {
    final existing = folders
        .where((folder) => (folder.location ?? folder.name) == location)
        .firstOrNull;
    final id = existing?.id ?? 'sample:$location';
    final selection = FolderSelection({
      'token': id,
      'id': id,
      'location': location,
      'rules': (existing?.rules ?? const FolderScanRules()).toMap(),
    });
    _pending[id] = selection;
    return selection;
  }

  @override
  Future<void> confirm(String token, FolderScanRules rules) async {
    final selection = _pending.remove(token);
    if (selection == null) return;
    final name = selection.location.split('/').last;
    folders
      ..removeWhere((f) => f.id == selection.id)
      ..add(
        LocalMusicFolder(
          id: selection.id,
          name: name,
          location: selection.location,
          hasAccess: true,
          rules: rules,
        ),
      );
  }

  @override
  Future<void> update(String id, FolderScanRules rules) async {
    final i = folders.indexWhere((f) => f.id == id);
    if (i < 0) return;
    final f = folders[i];
    folders[i] = LocalMusicFolder(
      id: f.id,
      name: f.name,
      location: f.location,
      hasAccess: f.hasAccess,
      storageAvailable: f.storageAvailable,
      lastScanAt: f.lastScanAt,
      rules: rules,
    );
  }

  @override
  Future<PlaylistDiscovery?> discover({bool choose = false}) async =>
      PlaylistDiscovery({'partial': false, 'items': <Object?>[]});

  @override
  Future<void> importPlaylist(String id) async {}

  /// 扫描结束后更新目录的扫描时间；[folderId] 为空时更新全部可用目录。
  void markScanned(String? folderId, DateTime at) {
    for (var i = 0; i < folders.length; i++) {
      final f = folders[i];
      if (!f.storageAvailable || (folderId != null && f.id != folderId)) {
        continue;
      }
      folders[i] = LocalMusicFolder(
        id: f.id,
        name: f.name,
        location: f.location,
        hasAccess: f.hasAccess,
        lastScanAt: at,
        rules: f.rules,
      );
    }
  }
}
