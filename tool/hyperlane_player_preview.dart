import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_look.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/preview/pc_preview_songs.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// 指定 ?style=starflow 或 --dart-define=ECHO_HYPERLANE=starflow。
/// 手机使用设备尺寸；桌面浏览器按手机安全区展示，?landscape=1 切换横屏。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PcPreviewSongs.load();
  final query = Uri.base.queryParameters;
  final look =
      HyperlaneLook.byId[query['style'] ??
          const String.fromEnvironment('ECHO_HYPERLANE')] ??
      HyperlaneLook.hyperlaneSp;
  final app = EchoApp(
    preview: true,
    settings: SettingsController(
      initial: {LyricsAppearance.styleKey: look.name},
    ),
    pageMemory: PageMemory(
      values: {'player/open': true, 'player/gestures-shown': true},
    ),
  );
  if (!kIsWeb) {
    runApp(app);
    return;
  }
  final wide = query['landscape'] == '1';
  final size = wide ? const Size(844, 390) : const Size(390, 844);
  final insets = wide
      ? const EdgeInsets.fromLTRB(44, 0, 44, 18)
      : const EdgeInsets.only(top: 47, bottom: 34);
  runApp(
    Builder(
      builder: (context) => ColoredBox(
        color: const Color(0xff14141b),
        child: Center(
          child: FittedBox(
            child: SizedBox.fromSize(
              size: size,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: size,
                  padding: insets,
                  viewPadding: insets,
                  viewInsets: EdgeInsets.zero,
                ),
                child: app,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
