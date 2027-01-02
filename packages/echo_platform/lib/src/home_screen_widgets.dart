import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 一行要显示在小组件上的歌词。
typedef HomeWidgetLyricLine = ({int atMs, String text});

/// 遥控模式下电脑正在播放的歌，小组件显示它而不是本机。
@immutable
class HomeWidgetRemote {
  const HomeWidgetRemote({
    required this.device,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.playing,
    required this.positionMs,
    required this.playbackRate,
    required this.durationMs,
    required this.hue,
    required this.canNext,
    required this.canPrevious,
  });

  final String device, trackId, title, artist;
  final bool playing, canNext, canPrevious;
  final int positionMs, durationMs;
  final double hue, playbackRate;

  Map<String, Object?> toChannel() => {
    'device': device,
    'trackId': trackId,
    'title': title,
    'artist': artist,
    'playing': playing,
    'positionMs': positionMs,
    'playbackRate': playbackRate,
    'durationMs': durationMs,
    'hue': hue,
    'canNext': canNext,
    'canPrevious': canPrevious,
  };
}

/// Android 桌面小组件。本机播放的歌名、进度和队列由原生直接读取；
/// 这里补上只有应用知道的：当前歌的歌词与封面色相，以及遥控中的电脑。
/// 电脑的播放、切歌按键通过 [bindCommands] 回到应用。
final class HomeScreenWidgets {
  const HomeScreenWidgets();
  static const _channel = MethodChannel('app.echo.platform/widgets');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// [lyrics] 为 null 表示还在加载、沿用已有；空列表表示这首歌没有歌词。
  Future<void> setTrack(
    String trackId, {
    double? hue,
    List<HomeWidgetLyricLine>? lyrics,
  }) => _send('setTrack', {
    'trackId': trackId,
    'hue': hue,
    'lyrics': lyrics
        ?.map((line) => {'at': line.atMs, 'text': line.text})
        .toList(),
  });

  Future<void> setRemote(HomeWidgetRemote? remote) =>
      _send('setRemote', remote?.toChannel());

  Future<void> setAppearance({
    required String background,
    required String theme,
  }) => _send('setAppearance', {'background': background, 'theme': theme});

  Future<({String background, String theme, bool editedByWidget})?>
  getAppearance() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getAppearance',
      );
      if (raw == null) return null;
      final bg = raw['background'];
      final theme = raw['theme'];
      if (bg is String && theme is String) {
        return (
          background: bg,
          theme: theme,
          editedByWidget: raw['editedByWidget'] == true,
        );
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// [action] 为 `toggle`、`next` 或 `previous`。
  void bindCommands(
    void Function(String action)? onCommand, {
    void Function(bool)? onLyricsPlaced,
    void Function(String background, String theme)? onAppearanceChanged,
  }) {
    _channel.setMethodCallHandler(
      onCommand == null
          ? null
          : (call) async {
              if (call.method == 'lyricsPlaced') {
                onLyricsPlaced?.call(call.arguments as bool);
                return;
              }
              if (call.method == 'appearanceChanged') {
                final args = call.arguments as Map;
                final bg = args['background'];
                final theme = args['theme'];
                if (bg is String && theme is String) {
                  onAppearanceChanged?.call(bg, theme);
                }
                return;
              }
              if (call.method != 'command') throw MissingPluginException();
              final action = (call.arguments as Map)['action'];
              if (action is String) onCommand(action);
            },
    );
  }

  Future<void> refreshPlacement() => _send('refreshPlacement', null);

  Future<void> _send(String method, Object? arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // 没有原生实现的平台（iOS、网页、测试）不显示小组件。
    } on PlatformException {
      // 小组件只是附加显示，失败不影响播放。
    }
  }
}
