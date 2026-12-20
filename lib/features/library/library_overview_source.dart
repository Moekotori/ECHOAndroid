import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

/// 设置「曲库」顶部总览要显示的数字。
@immutable
class LibraryOverview {
  const LibraryOverview({
    required this.tracks,
    required this.albums,
    required this.artists,
    required this.duration,
    required this.bytes,
    required this.hiRes,
    required this.lossless,
    required this.lossy,
    required this.dsd,
    required this.folders,
    this.lastScan,
  });

  final int tracks, albums, artists, bytes, folders;
  final Duration duration;

  /// 按格式分的曲目数；[lossless] 不含 [hiRes]。
  final int hiRes, lossless, lossy, dsd;

  /// 最近一次扫描完成的时间，从没扫过为 null。
  final DateTime? lastScan;
}

/// 设置「曲库」页的数据和操作：总览数字、扫描、音乐目录和扫描规则。
///
/// 真实曲库读原生实现，样例模式换成内存里的目录和规则。目录增删、规则改动后
/// 调 [changed]，总览和目录列表据此重读；扫描结束也会通知。
abstract class LibraryOverviewSource extends ChangeNotifier {
  Future<LibraryOverview> read();

  Stream<LocalScanSnapshot> get scanProgress;
  Future<LocalScanSnapshot> latestScan();

  /// 重扫已登记目录。未登记时申请系统音乐权限并扫描系统媒体库。
  Future<bool> rescan();
  Future<bool> cancelScan(String id);

  /// 扫描规则、选目录、目录规则和目录歌单的读写。
  LocalImportSettings get importSettings;

  Future<FolderSelection?> chooseFolder(
    BuildContext context,
    String? expected,
  ) => importSettings.select(expected);

  Future<List<LocalMusicFolder>> folders();
  Future<void> forgetFolder(String id);
  Future<void> scanFolder(String id, {bool reread = false});

  void changed() => notifyListeners();
}

class DeviceLibraryOverview extends LibraryOverviewSource {
  DeviceLibraryOverview(this.library);
  final LocalMusicLibrary library;

  @override
  Future<LibraryOverview> read() async {
    final (summary, folders) = await (
      const LocalLibraryStats().read(),
      library.folders(),
    ).wait;
    DateTime? last = summary.lastMediaScan;
    for (final folder in folders) {
      final at = folder.lastScanAt;
      if (at != null && (last == null || at.isAfter(last))) last = at;
    }
    return LibraryOverview(
      tracks: summary.tracks,
      albums: summary.albums,
      artists: summary.artists,
      duration: summary.duration,
      bytes: summary.bytes,
      hiRes: summary.hiRes,
      lossless: summary.lossless,
      lossy: summary.lossy,
      dsd: summary.dsd,
      folders: folders.length,
      lastScan: last,
    );
  }

  @override
  Stream<LocalScanSnapshot> get scanProgress => library.scanProgress;

  @override
  Future<LocalScanSnapshot> latestScan() => library.latestScan();

  @override
  Future<bool> rescan() async => await library.scanLibrary() != null;

  @override
  Future<bool> cancelScan(String id) => library.cancelScan(id);

  @override
  LocalImportSettings get importSettings => const LocalImportSettings();

  @override
  Future<List<LocalMusicFolder>> folders() => library.folders();

  @override
  Future<void> forgetFolder(String id) => library.forgetFolder(id);

  @override
  Future<void> scanFolder(String id, {bool reread = false}) =>
      library.startScan(folderId: id, forceMetadataRead: reread);
}

/// 应用装配处按真实或样例模式提供来源；没有本机曲库时为空，总览和目录不显示。
class LibraryOverviewScope extends InheritedWidget {
  const LibraryOverviewScope({
    super.key,
    required this.source,
    required super.child,
  });

  final LibraryOverviewSource? source;

  static LibraryOverviewSource? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LibraryOverviewScope>()
      ?.source;

  @override
  bool updateShouldNotify(LibraryOverviewScope old) => old.source != source;
}
