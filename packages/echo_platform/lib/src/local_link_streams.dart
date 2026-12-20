import 'package:flutter/services.dart';

typedef ResolveLocalLinkStream =
    Future<Uri?> Function(String sourceKey, String trackId);

/// Renews previously queued Echo Link grants using the current authenticated session.
final class LocalLinkStreams {
  const LocalLinkStreams();
  static const _channel = MethodChannel('app.echo.platform/link-playback');

  void bind(
    ResolveLocalLinkStream? resolve, {
    Future<Map<String, Object?>> Function(Map<Object?, Object?> cursor)?
    loadPage,
  }) {
    _channel.setMethodCallHandler(
      resolve == null
          ? null
          : (call) async {
              if (call.method == 'loadQueuePage' && loadPage != null) {
                return loadPage(call.arguments as Map<Object?, Object?>);
              }
              if (call.method != 'resolveStream') {
                throw MissingPluginException();
              }
              final arguments = call.arguments as Map;
              final url = await resolve(
                arguments['sourceKey'] as String,
                arguments['trackId'] as String,
              );
              return url?.toString();
            },
    );
  }
}
