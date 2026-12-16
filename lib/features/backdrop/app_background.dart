import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/page_surface.dart';
import '../settings/settings_controller.dart';
import 'background_files.dart';
import 'background_render.dart';

/// 四个主标签各自是否显示背景的设置键，顺序与底栏一致。
const backgroundTabKeys = ['bgHome', 'bgLibrary', 'bgLink', 'bgSettings'];

/// 自定义背景：读设置里的图片、取景和调色，生成一张处理好的整屏位图给各页面贴。
///
/// 原图只在换图时解码一次；拖动滑块时合并 80 ms 内的改动再重画，
/// 遮罩和显示范围不需要重画，立即生效。
class AppBackground extends ChangeNotifier {
  AppBackground({required this.settings, required this.files, this.pick}) {
    settings.addListener(_sync);
    _sync();
  }

  final SettingsController settings;
  final BackgroundFiles files;

  /// 打开系统图片选择器，返回图片字节；为 null 表示此平台不能选图。
  final Future<Uint8List?> Function()? pick;

  ui.Image? _source;
  String _sourceName = '';
  ui.Image? _rendered;
  double _luma = .5;
  List<Color> _accents = const [];
  PageBackdropData? _data;
  Set<int> _tabs = const {};
  Object? _look;
  Timer? _debounce;
  var _generation = 0;

  /// 刚移除、还能撤销的那张图的文件名；撤销期过了（[commitRemove]）才真正删文件。
  String? _removed;
  bool _disposed = false;

  /// 已保存图片的原图，取景页用。
  ui.Image? get source => _source;
  bool get hasImage => settings.text('bgImage').isNotEmpty;

  /// 刚移除的图还在，可以 [undoRemove]。
  bool get canUndoRemove => _removed != null && !hasImage;

  /// 第 [tab] 个主标签的背景；没有图片或该标签没开时为 null。
  PageBackdropData? forTab(int tab) => _tabs.contains(tab) ? _data : null;

  /// 不论显示范围，当前处理好的背景，设置页缩略图用。
  PageBackdropData? get preview => _data;

  Rect get crop => Rect.fromLTWH(
    settings.number('bgCropX'),
    settings.number('bgCropY'),
    settings.number('bgCropW'),
    settings.number('bgCropH'),
  );

  static Map<String, Object> cropValues(Rect crop) => {
    'bgCropX': crop.left,
    'bgCropY': crop.top,
    'bgCropW': crop.width,
    'bgCropH': crop.height,
  };

  BackgroundTone get _tone => (
    blur: settings.number('bgBlur'),
    brightness: settings.number('bgBrightness'),
    saturation: settings.number('bgSaturation'),
  );

  void _sync() {
    if (_disposed) return;
    final look = (settings.text('bgImage'), crop, _tone);
    if (look != _look) {
      _look = look;
      final immediate = _sourceName != look.$1;
      _debounce?.cancel();
      _debounce = immediate
          ? null
          : Timer(const Duration(milliseconds: 80), _render);
      if (immediate) unawaited(_render());
    }
    final tabs = {
      for (var i = 0; i < backgroundTabKeys.length; i++)
        if (settings.flag(backgroundTabKeys[i])) i,
    };
    final data = _rendered == null
        ? null
        : PageBackdropData(
            image: _rendered!,
            veil: settings.number('bgVeil'),
            luma: _luma,
            accents: _accents,
            cardTint: settings.number('bgCardTint'),
          );
    if (!setEquals(tabs, _tabs) || data != _data) {
      _tabs = tabs;
      _data = data;
      notifyListeners();
    }
  }

  Future<void> _render() async {
    final generation = ++_generation;
    final name = settings.text('bgImage');
    if (name != _sourceName) {
      final previous = _source;
      _source = null;
      _sourceName = name;
      if (name.isNotEmpty) {
        try {
          final bytes = await files.read(name);
          if (bytes != null) _source = await decodeBackground(bytes);
        } on Object catch (e) {
          debugPrint('背景图读取失败：$e');
        }
      }
      previous?.dispose();
      if (_disposed || generation != _generation) return;
    }
    final source = _source;
    ui.Image? next;
    var luma = .5;
    var accents = const <Color>[];
    if (source != null) {
      final view = ui.PlatformDispatcher.instance.implicitView;
      final ratio = view?.devicePixelRatio ?? 3;
      final physical = view?.physicalSize ?? Size.zero;
      final screen = physical.isEmpty ? const Size(390, 844) : physical / ratio;
      final aspect = screen.width / screen.height;
      try {
        next = await renderBackground(
          source,
          normalizeCrop(crop, _sizeOf(source), aspect),
          _tone,
          screen: screen,
          pixelRatio: ratio,
        );
        luma = await meanLuma(next);
        accents = await accentColors(next);
      } on Object catch (e) {
        debugPrint('背景图处理失败：$e');
      }
    }
    if (_disposed || generation != _generation) {
      next?.dispose();
      return;
    }
    final old = _rendered;
    _rendered = next;
    _luma = luma;
    _accents = accents;
    _data = null;
    _sync();
    // 页面里的 RawImage 持有各自的副本，这里放掉自己这份即可。
    old?.dispose();
  }

  /// 换一张新图：原图已解码好（取景页用过），直接接手，不必再读一遍文件。
  Future<void> adopt(Uint8List bytes, ui.Image decoded, Rect crop) async {
    final old = settings.text('bgImage');
    final name = await files.write(bytes);
    if (_disposed) {
      decoded.dispose();
      return;
    }
    final previous = _source;
    _source = decoded;
    _sourceName = name;
    settings.setAll({'bgImage': name, ...cropValues(crop)});
    previous?.dispose();
    if (old.isNotEmpty && old != name) unawaited(files.delete(old));
    await commitRemove();
  }

  /// 移除背景。图片文件先留着，[undoRemove] 能原样找回（取景和调色本来就没动），
  /// 换新图或 [commitRemove] 时才删除。
  Future<void> remove() async {
    final old = settings.text('bgImage');
    if (old.isEmpty) return;
    await commitRemove();
    _removed = old;
    settings.set('bgImage', '');
    notifyListeners();
  }

  void undoRemove() {
    final name = _removed;
    if (name == null || hasImage) return;
    _removed = null;
    settings.set('bgImage', name);
    notifyListeners();
  }

  /// 撤销期结束：删掉刚移除的图。
  Future<void> commitRemove() async {
    final name = _removed;
    if (name == null) return;
    _removed = null;
    if (!_disposed) notifyListeners();
    await files.delete(name);
  }

  @override
  void dispose() {
    _disposed = true;
    if (_removed case final name?) unawaited(files.delete(name));
    _debounce?.cancel();
    settings.removeListener(_sync);
    _source?.dispose();
    _rendered?.dispose();
    super.dispose();
  }
}

Size _sizeOf(ui.Image image) =>
    Size(image.width.toDouble(), image.height.toDouble());

/// 解码背景图原件。原生选图已把长边缩到 2560 以内。
Future<ui.Image> decodeBackground(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

class BackgroundScope extends InheritedNotifier<AppBackground> {
  const BackgroundScope({
    super.key,
    required AppBackground background,
    required super.child,
  }) : super(notifier: background);

  static AppBackground of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BackgroundScope>()!.notifier!;

  static AppBackground? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BackgroundScope>()?.notifier;
}
