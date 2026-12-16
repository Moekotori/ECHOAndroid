/// 「Afterglow」的引擎画面：Android 用 WebView，网页预览用 iframe，都加载 `assets/jizura/host.html`。
///
/// 两边构造参数相同：[JizuraView.onReady] 交回一个 [JizuraCall]，用它调宿主页的 `echo.<方法>(数据)`；
/// 宿主页发回的消息（ready、look、scheme、perf）经 [JizuraView.onMessage] 交回。
/// 画面本身不接收手势，点按由上层的控件层处理。
library;

export 'jizura_view_io.dart'
    if (dart.library.js_interop) 'jizura_view_web.dart';

/// 调用宿主页的 `echo.<method>(data)`；data 须能编成 JSON。
typedef JizuraCall = void Function(String method, Object? data);

/// 宿主页发回的一条消息，`type` 为 ready、look、scheme 或 perf。
typedef JizuraMessage = Map<String, Object?>;

/// 宿主页在资源包里的位置；它按相对路径引用 `third_party/jizura/jizura.js`。
const jizuraHostAsset = 'assets/jizura/host.html';
