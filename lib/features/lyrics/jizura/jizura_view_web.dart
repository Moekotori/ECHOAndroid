import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'jizura_view.dart';

/// 网页预览：iframe 加载宿主页，双方用 postMessage 通信，只认这个 iframe 发来的消息。
class JizuraView extends StatefulWidget {
  const JizuraView({super.key, required this.onReady, required this.onMessage});

  final ValueChanged<JizuraCall> onReady;
  final ValueChanged<JizuraMessage> onMessage;

  @override
  State<JizuraView> createState() => _JizuraViewState();
}

class _JizuraViewState extends State<JizuraView> {
  static var _next = 0;
  final _type = 'echo-jizura-${_next++}';
  late final web.HTMLIFrameElement _frame;
  late final JSFunction _listener = _receive.toJS;

  @override
  void initState() {
    super.initState();
    _frame = web.HTMLIFrameElement()
      ..src = ui_web.assetManager.getAssetUrl(jizuraHostAsset)
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.pointerEvents = 'none'
      ..style.background = '#000';
    ui_web.platformViewRegistry.registerViewFactory(_type, (int _) => _frame);
    web.window.addEventListener('message', _listener);
  }

  void _receive(web.MessageEvent event) {
    if (event.source != _frame.contentWindow) return;
    final data = event.data.dartify();
    if (data is! Map || data['jizura'] is! Map) return;
    final message = (data['jizura'] as Map).cast<String, Object?>();
    if (message['type'] == 'ready') widget.onReady(_call);
    widget.onMessage(message);
  }

  void _call(String method, Object? data) {
    if (!mounted) return;
    _frame.contentWindow?.postMessage(
      {'echo': method, 'data': data}.jsify(),
      '*'.toJS,
    );
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _type);
}
