import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/page_memory.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:material_ui/material_ui.dart';

/// 字排海报播放页预览：样例模式的完整应用，播放页样式预设为「字排海报」并在启动时打开，
/// 装在 390×844 的手机框里，顶栏、播控条和工具栏都与正式版相同。
///
/// flutter build web -t tool/poster_player_preview.dart -o build/poster-preview
void main() => runApp(const _PhoneFrame());

class _PhoneFrame extends StatelessWidget {
  const _PhoneFrame();

  static const _size = Size(390, 844);
  static const _insets = EdgeInsets.only(top: 47, bottom: 34);

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.of(context);
    return ColoredBox(
      color: const Color(0xFFE4E5E8),
      child: Center(
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              width: _size.width,
              height: _size.height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(44),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 40,
                    offset: Offset(0, 16),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(44),
                child: MediaQuery(
                  data: view.copyWith(
                    size: _size,
                    padding: _insets,
                    viewPadding: _insets,
                    viewInsets: EdgeInsets.zero,
                  ),
                  child: EchoApp(
                    preview: true,
                    settings: SettingsController(
                      initial: {LyricsAppearance.styleKey: 'type_poster'},
                    ),
                    pageMemory: PageMemory(values: {'player/open': true}),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
