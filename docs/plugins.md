# ECHO 移动端插件系统

入口为「设置 → 插件」。Android 可以从本地 ZIP 或 HTTPS 链接安装，导出 ZIP，逐项授权、启用、停用和删除插件。内置「随心听」示例包含首页卡片、播放器快捷控制、独立页面、浅色与深色配色、歌词样式和渐变背景。新装插件及其权限均处于关闭状态。播放器下方的扩展按钮在有已授权组件时出现。

## 当前交付边界

- **界面扩展**：首页 `home`、播放器扩展抽屉 `player`、独立页面 `page` 三个插槽。首页原生区块与插件卡片可以在「组件排列」中混排、隐藏和恢复默认。播放器组件和独立页面各自可排序与隐藏。
- **自定义参数**：开关、滑块、选项、文字、颜色；声明后自动生成参数面板，页面内也可嵌入同一个参数控件。参数可以绑定文字、字号、颜色、间距、圆角和显示条件。
- **外观扩展**：在「设置 → 外观 → 插件外观方案」选择应用配色，或在「设置 → 歌词 → 插件歌词外观」分别选择歌词样式和背景。启用并授权后可选择，停用或撤权时回退到常规设置。
- **行为扩展**：JavaScript 沙箱、播放信息与事件、播放控制、曲库搜索、私有存储、HTTP、日志和定时器，复用固定版本的 ECHOAndroid 内核。声明式操作支持页面跳转、播放控制、定位、提示、脚本按钮及组合操作。
- **自定义音源**：Android 插件可以提供分页搜索、专辑／歌单／艺人／文件夹目录、点播地址、播放封面和同步歌词。从「统一搜索 → 插件音源」或「设置 → 插件 → 插件音源」选择来源，可点播、播放本页、插入下一首和追加队列。
- **用户配置**：参数、组件顺序、显隐和外观选择保存在独立的 `plugins.settings.json`。复制配置可以分享给其他用户；导入完整校验后一次应用，永远不会自动授权或启用插件。未知插件的参数不会导入，已安装插件的未知参数或非法值会拒绝整个配置。
- **平台**：Android 执行脚本；Web / iOS 当前只有声明式样例预览，不能执行或导入任意脚本。脚本运行时跟随 Flutter 引擎，不保证应用进程结束后的后台任务。

全局配色与歌词排版使用声明式属性。自定义 Flutter 渲染代码、歌词候选选择流程、音频 DSP / 解码器、插件商店、签名与自动更新尚未接入。

## 开发入口

- [契约与校验](../lib/features/plugins/plugin_manifest.dart)：声明式 UI 和参数。
- [应用级管理](../lib/features/plugins/plugin_controller.dart)：安装快照、权限状态、参数、显隐、排序、配置读写；页面不创建脚本会话。
- [原生运行时接口](../packages/echo_platform/lib/src/plugin_runtime.dart) → [Android 接线](../packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoPluginsChannel.kt)。脚本只得到公开的播放元数据，不接触媒体路径、配对凭据、PCM 或 Android API。
- [渲染器和插槽](../lib/features/plugins/plugin_surface.dart)、[管理页](../lib/features/plugins/plugins_page.dart)、[插件详情](../lib/features/plugins/plugin_detail_page.dart)、[组件排列](../lib/features/plugins/plugin_layout_page.dart)、[独立页面](../lib/features/plugins/plugin_page.dart)。所有页面复用正式控件。
- [完整示例源码](../examples/plugins/custom-dashboard/echo-plugin.json)、[示例脚本](../examples/plugins/custom-dashboard/main.js)、[打包脚本](../tool/package_plugin.py)。

直接查看手机布局：

```sh
flutter run -d chrome --dart-define=ECHO_PREVIEW=true --dart-define=ECHO_PAGE=plugins --dart-define=ECHO_PLUGIN_SAMPLE=true
```

去掉 `ECHO_PAGE=plugins` 可在样例首页和播放器查看同一组组件。样例参数仅在内存中保存；正式 Android 存档持久化。样例不会执行 JavaScript。

## 插件包

ZIP 根目录包含 `echo-plugin.json` 和 `main.js`。`format` / `api` 沿用旧 Android 的 `1`，新增可选的 `mobile` 描述。旧包无需 `mobile`，仍可打开脚本页面。

```json
{
  "format": 1,
  "api": 1,
  "id": "author.example",
  "name": "Example",
  "version": "1.0.0",
  "entry": "main.js",
  "summary": "Custom listening card",
  "permissions": ["ui.home", "playback.read"],
  "mobile": {
    "api": 1,
    "settings": [{"key": "size", "label": "Title size", "type": "slider", "min": 14, "max": 32, "default": 22}],
    "actions": {},
    "surfaces": [{
      "id": "card", "slot": "home", "title": "Now listening",
      "root": {"type": "card", "children": [
        {"type": "text", "text": "{{playback.title}}", "size": "{{settings.size}}"}
      ]}
    }]
  }
}
```

```sh
python3 tool/package_plugin.py examples/plugins/custom-dashboard /tmp/custom-dashboard.zip
```

`assets/plugins/custom-dashboard.zip` 是随应用分发的可导入包，修改示例源码后用同一命令重新生成此文件。导出包不包含运行时 `storage.json`、宿主授权或用户参数；分享参数使用「复制配置」。ZIP 只提供打包和传输，不提供作者身份验证。从本地导入同 ID 的包会更新原插件，沿用仍在声明中的授权，新增权限保持关闭。

## 自行托管插件

用打包脚本生成 ZIP，上传到开发者自己维护的 HTTPS 下载地址，例如发布页的附件直链。用户打开「设置 → 插件 → 添加插件 → 从链接安装」，粘贴直链。下载后显示插件名称、ID、版本、下载主机和申请的权限，确认后安装。新插件初始停用，需到详情逐项授权并启用。

链接须直接返回插件包，下载最多跟随 3 次 HTTPS 重定向。主机名用于识别下载来源，插件名称和 ID 来自包内清单。已有相同 ID 时从链接安装会拒绝覆盖，确认更新来源后可用「导入插件包」更新。

## 界面声明

`mobile.api` 为 `1`。最多 48 个参数、16 个界面、64 个操作、256 个控件，控件嵌套最多 10 层，每个容器最多 32 个子控件。

| 控件 | 内容与属性 |
| --- | --- |
| `column` | `children`、`gap`、`align`（start / center / end） |
| `row` | 等宽的 `children`、`gap`，窄屏自动折行，文字换行和截断 |
| `card` | `children`、`gap`、`padding`、`radius`、`background` |
| `text` | `text`、`size`、`bold`、`color`、`align`，最多显示 12 行 |
| `button` | `label`、`action`（操作 ID）、`radius`、`color` |
| `cover` | 本机当前歌曲封面、`size`、`radius`；需 `playback.read` |
| `progress` | 当前歌曲进度、`height`、`radius`、`color`；需 `playback.read` |
| `setting` | `key`：参数 ID，嵌入正式参数控件 |
| `spacer` / `divider` | `height` / `color` |

文字使用 `{{settings.key}}` 或 `{{playback.title}}` 插值。数值和颜色属性可使用同样的绑定，宿主对最终尺寸做有界钳制。颜色接受 `fg`、`muted`、`surface`、`background`、`#RRGGBB` 或 `#RRGGBBAA`。字号限制 10–64，圆角 0–80，间距和内边距 0–64，封面 24–280。网络图片暂未开放。

每个控件可添加 `"when": {"key": "showAlbum", "equals": true}`。条件只能引用已声明参数，值必须匹配参数类型。`playback` 可绑定 `title`、`artist`、`album`、`playing`、`positionMs`、`durationMs`；没有读取授权时这些值为空，封面和进度也不提供播放信息。播放对象始终是手机，遥控 PC 不在这些操作的作用域内。

参数必须有 `key`、`label`、`type`、`default`。`slider` 可声明 `min` / `max`；`choice` 用 `options` 声明最多 32 个文字选项；`text` 最多 1000 字符；`color` 使用十六进制格式。隐藏条件、操作引用和重复 ID 会在解析阶段校验。无效移动界面会显示错误并关闭其界面贡献，原脚本仍受独立沙箱约束。

## 应用配色和歌词外观

在 `mobile` 中添加 `themes` 或 `lyricsStyles`。每类最多 12 项，每项有唯一 `id` 和显示用 `title`。配色声明 `ui.theme`，歌词样式声明 `ui.lyrics`。歌词背景不单独选择，由样式自带。

| 字段 | 可设置属性 |
| --- | --- |
| `themes` | `light` / `dark` 两份色板。每份可设置 `background`、`surface`、`surfaceHigh`、`foreground`、`secondary`、`muted`、`line`、`glass`、`accent`。未指定的颜色沿用相应内置配色。 |
| `lyricsStyles` | `align`（`start` / `center` / `end`）、`sizeScale`（0.75–1.6）、`rowSpacing`（1.25–3.2 倍字号）、`anchor`（0.15–0.75）、`padding`（0–64）、`dimOpacity`（0.08–1）、`currentWeight` / `restWeight`（100–900）、`lineOnCover`、`edgeFade`、`accentCurrent`。自带背景：纵向渐变 `start` / `end`、文字色 `ink`、逐字及强调色 `accent`，以及是否同时铺满封面页的 `coversPlayer`；四种颜色都未声明时使用默认的封面流光。 |

颜色使用 `#RRGGBB` 或 `#RRGGBBAA`。属性可用 `{"setting": "accent"}` 引用同一插件的参数，颜色对应 `color`、数字对应 `slider`、开关对应 `toggle`、对齐对应 `choice`。参数变更实时生效，数字绑定按属性范围限制。主题的 `accent` 替代该主题下的封面强调色。歌词继续使用宿主的播放时钟与逐字绘制。

共享配置用可选的 `appearance` 字段保存 `theme`、`lyricsStyle` 的选择，值为 `插件 ID/方案 ID`，`null` 恢复常规设置。旧配置可继续导入，其中的 `lyricsBackdrop` 和旧插件的 `lyricsBackdrops` 声明会被忽略。首页布局在同一个 `layout.home` 中保存原生区块和插件卡片顺序，原生区块用 `builtin:` 前缀。

## 声明式操作与权限

| 类型 | 字段 | 权限 |
| --- | --- | --- |
| `play` / `pause` / `toggle` / `previous` / `next` | 无 | `playback.control` |
| `seek` | `amount`：绝对毫秒 | `playback.control` |
| `seekRelative` | `amount`：相对毫秒，可为负数 | `playback.control` |
| `page` | `target`：本插件 page 插槽的 ID | `ui.page` |
| `script` | `target`：传给 `onAction` 的 ID | `ui.page`，且平台支持脚本 |
| `toast` | `target`：提示内容 | 无 |
| `sequence` | `steps`：同插件内的操作 ID | 所有步骤所需权限 |

组合操作最多 4 层，每层 8 个引用，一次最多 24 个实际步骤，禁止循环。执行前检查全部权限，每一步执行前再次核对插件状态。播放操作发到现有 `PlayerController`，继续使用同一原生播放会话。不同于授权，操作是否完成仍以播放器状态为准。

插槽另需 `ui.home`、`ui.player` 或 `ui.page`。停止、删除或撤销插槽权限后立即撤下组件；撤销播放读取权限后，绑定不再显示播放数据。当前只支持插件自己的参数，不能修改任意宿主设置。

## 脚本

沿用 [旧 Android 插件 API](../third_party/echoandroid/docs/plugins.md) 的 `onLoad`、`onEnable`、`onDisable`、`onPageOpen`、`onPlayback`、`onAction` 和 `echo.*` 方法。脚本页面仍支持文字、按钮、列表；丰富布局通过 `mobile.surfaces` 声明。

新增 `onSettings(values)`，参数为当前插件的参数对象。显式启用时，宿主先传递参数；运行中改参数也会调用。冷启动恢复由异步安装快照接线，脚本需接受初次空对象和随后到达的完整参数。禁用后参数仍保留，重新启用会再次传入。

沙箱源码来自 `third_party/echoandroid` 固定子模块（`2f3cdfcfa4cf021084112c8f1ce6195405cab340`），遵循其 [LICENSE](../third_party/echoandroid/LICENSE)。[移动扩展补丁](../android/patches/plugins.patch) 提供插槽权限、参数和音源 hook 及回归用例，与 Gradle 的缓存副本一起使用。HTTP 适配由同版本 `app/.../plugin/EchoPluginHttp.kt` 改编。

普通 hook 的执行预算约 2 秒；越界脚本自动停用。ZIP 最大 1 MiB、最多 64 个文件、单文件 256 KiB、解压总量 1 MiB。拒绝路径穿越、绝对路径和盘符。网络响应最多 256 KiB，不允许 URL 内置用户名和密码，最多 3 次重定向。脚本线程与音频回调分开。仅有启用且获准读取播放信息的插件时才每 2 秒送进度；切到后台停止此订阅。界面进度只在相应页面可见且正在播放时运行局部时钟。

## 自定义音源 SDK

每个插件可提供一个音源，名称使用插件包的 `name`。在清单的 `permissions` 声明 `source.provider` 和 `network`，用户启用插件并授予两项权限后，音源才会出现。宿主只向用户打开的音源发起请求，在该音源页面里提交搜索才会发送关键词。

| 脚本入口 | 输入和输出 |
| --- | --- |
| `onSourceSearch(request)` | 输入 `{query, page, pageSize}`，返回 `{tracks, collections?, hasMore}`。曲目包含稳定的 `providerTrackId`（最长 256 字符）、`title`，可选 `artist`、`album`、`durationMs`。没有匹配时返回 `{tracks: [], hasMore: false}`。 |
| `onSourceBrowse(request)`（可选） | 输入 `{collectionId, page, pageSize}`，返回 `{tracks?, collections?, hasMore}`，至少提供一个列表字段。打开音源时 `collectionId` 为 `null`，打开子目录时为该目录的 ID。旧插件未实现此钩子时，根目录继续调用 `onSourceSearch`，关键词为空。 |
| `onSourceResolve(request)` | 点歌时收到 `{providerTrackId}`，同步返回 `{url, mimeType?, artworkUrl?, lrc?}`。音频和封面地址都须为带主机名的 HTTP 或 HTTPS URL，最长 2,000 字符，禁止 URL 用户名和密码。无扩展名的普通音频可传 `audio/mpeg`、`audio/flac` 等。无扩展名的 HLS 清单传 `application/x-mpegURL` 或 `application/vnd.apple.mpegurl`。以 `.m3u8` 结尾的 URL 会直接按 HLS 清单打开。 |

集合条目使用 `{id, kind, title, subtitle?}`。`id` 由插件提供，最长 256 字符，在该音源内保持稳定。`kind` 可为 `folder`、`album`、`playlist` 或 `artist`。页码从 1 开始，每页曲目与集合共最多 20 项，最多请求 1,000 页。

封面与歌词可独立提供。`artworkUrl` 用于当前曲目的播放器封面，由 Android 按需读取，支持系统可解码且不超过 512 KiB、宽高各不超过 1,024 像素的图片。填写可直达的地址。 `lrc` 支持标准和增强 LRC，最长 32,768 字符、每行最长 2,048 字符，沿用播放器的逐行与逐字时钟。

插件负责目录、过滤和地址解析，可用已有的 `echo.net.fetch`。这些 hook 均沿用约 2 秒的脚本执行预算。临时错误可抛异常供用户重试。

点歌可播放单曲，「播放本页」按当前页顺序替换手机队列，最多 20 首。曲目菜单可选「下一首播放」或「加入播放队列」，也可一次将本页追加到队尾。加入空队列时保持暂停。排队保存曲目 ID 和显示信息，Media3 准备播放或预缓冲该项时才调用 `onSourceResolve` 并核对授权，按实际返回的地址与 MIME 选择播放器。提示播放错误时，可在播放器重试。解析地址留在 Android 原生层，插件队列为本次会话所有，重启后从音源重新点播。

在「设置 → 插件」点击「安装音源示例」，打开「我的音源」，授予两项权限并启用。在自定义参数可填写两首音频直链，并为第一首填入封面和开头一句歌词。点击「打开音源」，进入「我的直链」文件夹即可点播或播放本页。[示例清单](../examples/plugins/custom-source/echo-plugin.json) · [示例脚本](../examples/plugins/custom-source/main.js)

```sh
python3 -X utf8 tool/package_plugin.py examples/plugins/custom-source assets/plugins/custom-source.zip
```

## 本次短验证

```sh
flutter analyze lib/features/plugins packages/echo_platform/lib/src/plugin_runtime.dart test/plugins_test.dart
flutter test test/plugins_test.dart test/plugin_sources_test.dart
cd android
./gradlew :echo_platform:compileDebugKotlin :core:plugin:testDebugUnitTest --console=plain
```

Flutter 用例覆盖权限撤销、播放信息隔离、声明校验、配置持久化、插件外观、布局及音源选择、分页、搜索和点播请求。原生用例覆盖旧版沙箱、安装包、HTTP、参数 hook，以及音源授权、结果校验与解析。Android 真机短验用已知可播的音频直链，分别核对音源浏览、点播出声和撤权后入口消失。完整 APK 发布和 iOS 脚本支持另行验收。
