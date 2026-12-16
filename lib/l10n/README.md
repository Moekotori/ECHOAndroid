# ECHO 界面国际化

「设置 → 外观 → 语言」提供跟随系统、简体中文、繁體中文、English 和日本語。应用默认跟随系统语言列表，匹配不到时使用简体中文。系统报告 `zh-Hant`，或只报告 `zh-HK`、`zh-MO`、`zh-TW` 时使用繁体中文。系统报告 `ja-JP` 时使用日语。切换立即作用于当前 Flutter 页面。`settings.json` 保存 `system` 或 BCP 47 语言标签，例如 `zh`、`zh-Hant`、`en`、`ja`，并兼容早期版本保存的显示文字。

## 新增语言

1. 在 `lib/l10n` 从 `app_en.arb` 新建 `app_<locale>.arb`，例如 `app_ja.arb`。更新 `@@locale`，将 `languageName` 写成该语言的自称，例如 `日本語`。区分地区或书写系统时按 Flutter 的命名使用下划线，例如 `app_zh_Hant.arb`。
2. 翻译消息值，保留消息键、占位符名称和 ICU 复数结构。参数类型、格式和译注统一在英文模板的 `@messageKey` 中维护。带引号的文案遵循 `l10n.yaml` 中的 ICU 转义配置。
3. 跑 `flutter gen-l10n`，检查 `.dart_tool/echo_untranslated_messages.json`，再跑 `flutter test test/localization_test.dart`。测试会检查所有支持语言的消息键与英文模板一致，且译文非空。语言选择器从生成的支持列表读取名称，新增资源后会自动出现。
4. 更新 `ios/Runner/Info.plist` 的 `CFBundleLocalizations`。需要增加系统通知或权限提示的译文时，同时更新对应平台的原生资源。繁体中文的 Android 资源使用 `values-b+zh+Hant`，iOS 权限文案使用 `zh-Hant.lproj/InfoPlist.strings`。打开手机尺寸的应用，确认该语言的导航、设置搜索和长文案布局。

## 新增界面文案

- 在英文模板和受支持的翻译资源里添加语义明确的键，界面通过 `context.l10n` 读取。状态或业务数据以 ID、枚举或错误码传递，在显示时转换成文字。
- 包含曲目数、设备名、时长的句子用完整 ICU 消息及具名占位符。使用 `intl` 格式化日期和数字时传入 `context.l10n.intlLocale`。曲名、艺人、歌词、设备名等内容直接展示来源数据。
- 翻译资源提交到仓库。`lib/l10n/generated` 由 Flutter 生成，开发、测试和 CI 可通过 `flutter pub get` 或 `flutter gen-l10n` 重建。
- 内置主题的选择值是稳定 ID。画廊和设置摘要通过 `themePresetName` 读取同一套译文。
- Android 原生通知和 iOS 权限说明使用系统语言及原生资源，Flutter 设置控制应用内界面。Web 样例的语言选择随当前会话保存。
- 方向相关组件使用 `EdgeInsetsDirectional` 与 `AlignmentDirectional`，引入从右到左书写的语言时检查导航、手势和图标方向。

[Flutter 国际化文档](https://docs.flutter.dev/ui/internationalization)
