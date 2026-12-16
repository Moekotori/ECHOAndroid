import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'jizura_view.dart';

/// Android / iOS：WebView 加载打包进应用的宿主页，只放行本地资源，外链导航一律拦下。
/// 引擎运行时会向 Google Fonts 取字体，那是页面内的资源请求，不是导航。
class JizuraView extends StatefulWidget {
  const JizuraView({super.key, required this.onReady, required this.onMessage});

  final ValueChanged<JizuraCall> onReady;
  final ValueChanged<JizuraMessage> onMessage;

  @override
  State<JizuraView> createState() => _JizuraViewState();
}

class _JizuraViewState extends State<JizuraView> {
  late final WebViewController _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0xFF000000))
    ..addJavaScriptChannel('EchoHost', onMessageReceived: _receive)
    ..setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) => request.url.startsWith('file:')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ),
    )
    ..loadFlutterAsset(jizuraHostAsset);

  void _receive(JavaScriptMessage message) {
    final Object? value;
    try {
      value = jsonDecode(message.message);
    } on FormatException {
      return;
    }
    if (value is! Map<String, Object?>) return;
    if (value['type'] == 'ready') widget.onReady(_call);
    widget.onMessage(value);
  }

  void _call(String method, Object? data) {
    if (!mounted) return;
    _web
        .runJavaScript('window.echo && echo.$method(${jsonEncode(data)})')
        .ignore();
  }

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: WebViewWidget(controller: _web));
}
