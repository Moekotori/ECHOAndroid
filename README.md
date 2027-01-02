<div align="center">
  <img src="assets/branding/echo-app-icon.png" width="96" alt="ECHO">
  <h1>ECHO Mobile</h1>
  <p>开源的本地音乐播放器</p>
  <p><strong><a href="https://github.com/Moekotori/ECHOAndroid/releases/latest">下载 Android 版</a></strong> · Android 8.0 及以上</p>
</div>

多数手机选 **ARM64 版**。不确定架构就选文件名不带 `arm64` 的通用版，支持 `arm64-v8a`、`armeabi-v7a` 和 `x86_64`。

检查更新请到「设置 → 关于 → 软件更新」。

## 关于移动端 ECHO Pro

**移动端的 ECHO Pro 纯属自愿赞助。** 即使您不付费，我们也不会限制您使用重要功能。您随时都可以[克隆本仓库，自行构建](#开发与构建)。

如果 ECHO 让您听歌更开心了，欢迎赞助，也欢迎支持我们的Steam版本(PC端才是我们的主阵地!)
大家愿意花时间反馈问题、分享使用体验，也是在支持我们!谢谢你们!

## 反馈问题

在 [GitHub Issues](https://github.com/Moekotori/ECHOAndroid/issues) 反馈时，请附上机型、系统版本、ECHO 版本和复现步骤。

**大家互不相欠。** 反馈和回复时都请文明礼貌，不要一股*味道来骂开发者，觉得不好用可直接卸载软件.

## 本地音乐

- **曲库**　选好音乐文件夹，下拉刷新即可导入新歌。长按多选，在曲目菜单里可改标签和封面。
- **歌词**　支持逐字高亮，逐行歌词也能模拟逐字效果。横屏时封面和歌词左右并排。
- **双屏掌机**　从侧边菜单打开「双屏歌词」，上屏看词，下屏用手柄选歌。
- **USB DAC**　接上设备，开启 USB 独占并授权。底部播放栏会显示当前输出设备。

## Echo Link
这是ECHO的特色功能，若需要使用请购入PC端 ECHO Pro，当然，移动端所有链接代码都是开源的，您也可以完全自行适配而不是骂开发者圈钱

手机可以直接听电脑里的歌，也可以遥控电脑播放。

两端连上同一局域网后，在电脑上开启 Echo Link，再到手机的「互联」里选电脑配对。搜不到时，输入电脑的局域网 IP 或粘贴配对链接。

## 项目架构

[工程地图](MAP.md) · [Echo Link 双端验收矩阵](ECHO-LINK.md) · [迁移计划](PLAN.md)

<details>
<summary>源码入口与播放流程</summary>

```mermaid
flowchart TD
    App["Flutter · 曲库、播放器、歌词、互联"]
    App <-->|本机查询、播放控制与状态| Platform["echo_platform"]
    App <-->|远程曲库与播放会话| Link["echo_link"]
    Platform --> Android["Android · Kotlin / JNI"]
    Platform --> iOS["iOS · Swift / AVPlayer"]
    Android --> DB["Room 曲库"]
    Android --> Player["Media3 播放服务"]
    Link <-->|Echo Link| PC["ECHO 电脑版"]
```

- **界面**　[EchoApp](lib/app/echo_app.dart) 初始化曲库、播放器和设备会话，[AppShell](lib/app/app_shell.dart) 管理导航。页面见 [lib/features](lib/features/)，共用控件见 [lib/design](lib/design/)。
- **Android 播放**　[曲库页](lib/features/library/device_library_page.dart)通过 [LocalMusicLibrary](packages/echo_platform/lib/src/local_music_library.dart) 分页读取 Room。[PlayerController](lib/features/player/player_controller.dart) 通过 [LocalPlayback](packages/echo_platform/lib/src/local_playback.dart) 和 [Android 端](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoPlaybackChannel.kt)的原生通道控制 Media3。进度条和歌词共用播放时钟。
- **原生模块**　[Gradle 配置](android/settings.gradle.kts)从 [ECHOAndroid 子模块](third_party/echoandroid)引入扫描、播放和 USB 音频模块，再应用[本地补丁](android/patches/)。[iOS 实现](packages/echo_platform/ios/)使用 AVPlayer。
- **Echo Link**　[echo_platform](packages/echo_platform/) 负责设备发现和凭据存储。每台电脑由一个 [CompanionSession](packages/echo_link/lib/src/client.dart) 管理配对和状态订阅。选手机播放时，手机[获取音频流地址](lib/features/connect/pc_stream_track.dart)并在本地解码。

</details>

## 开发与构建

使用 Flutter 3.50.1 stable 和 Dart 3.14。先将 Flutter 的 `bin` 目录加入 PATH。

```sh
git clone --recurse-submodules https://github.com/Moekotori/ECHOAndroid.git
cd ECHOAndroid
flutter pub get
```

### 快速预览

浏览器预览使用样例曲目。

```sh
flutter run -d chrome
```

外观默认跟随系统，可追加 `--dart-define=ECHO_THEME=dark` 或 `--dart-define=ECHO_THEME=light` 固定主题。

### Android 真机与模拟器

- 缺少子模块时，运行 `git submodule update --init`。
- 在 SDK Manager 安装 `platforms;android-37.0`、`ndk;27.2.12479018` 和 `cmake;3.22.1`。
- Windows 还需在 WSL 安装同版本的 Linux NDK、Python 3 和 `make`。可用 `-PechoFfmpegWslDistribution=<发行版>` 指定 WSL 发行版。

连接手机或启动模拟器后，用 `flutter devices` 查看设备 ID，再运行 `flutter run -d <设备ID>`。追加 `--dart-define=ECHO_PREVIEW=true` 可进入样例模式。

Android 8 和 9 可用 `adb shell getprop ro.product.cpu.abilist` 确认架构。支持 `arm64-v8a` 就选 `echo-android-arm64-debug`，仅支持 `armeabi-v7a` 则选 `echo-android-armv7-debug`。调试包可从 Android CI 下载或本地构建。

```sh
flutter build apk --debug --split-per-abi --target-platform android-arm,android-arm64
```

调试包的应用 ID 是 `app.echo.android.dev`，可以和正式版同时安装。

### Echo Link 调试

Android 官方模拟器连接宿主机用 `10.0.2.2:26789`。端口以电脑端设置为准。应用切到后台时暂停监听。

### 静态分析与测试

```sh
flutter analyze
flutter test test/companion_session_test.dart test/link_hub_test.dart
```

## 致敬与感谢

- 特别感谢 **[NeriPlayer](https://github.com/cwuom/NeriPlayer)** 和 [NeriPlayer-Core](https://github.com/cwuom/NeriPlayer-Core) 的作者 cwuom（ouom）与贡献者。[移植说明与署名](third_party/neri/README.md)
- 歌词排版与解码 · [JIZURA](https://github.com/852wa/JIZURA)、[qrc-decoder](https://github.com/apoint123/qrc-decoder)
- 播放与音频解码 · [AndroidX Media3](https://github.com/androidx/media)、[FFmpeg](https://ffmpeg.org/)、[WavPack](https://www.wavpack.com/)
- 耳机校正 · [AutoEq](https://github.com/jaakkopasanen/AutoEq)

其他项目及许可见「设置 → 关于 → 开源许可」。

## 许可证

ECHO Mobile 采用 [GNU General Public License 第 3 版](LICENSE)（`GPL-3.0-only`），另有许可声明的部分除外。

[ECHOAndroid 子模块](third_party/echoandroid)及标明 AGPL 的移植代码保留原有的 [AGPL-3.0](third_party/echoandroid/LICENSE) 许可。组合使用时请参阅两份许可证的第 13 条。第三方代码、模型、字体和数据沿用各自的许可。

## Star History

[查看 Moekotori/ECHOAndroid 的交互式图表](https://www.star-history.com/?repos=Moekotori%2FECHOAndroid&type=date&legend=top-left)

<a href="https://www.star-history.com/?repos=Moekotori%2FECHOAndroid&amp;type=date&amp;legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=Moekotori/ECHOAndroid&amp;type=date&amp;legend=top-left&amp;theme=dark">
    <img src="https://api.star-history.com/chart?repos=Moekotori/ECHOAndroid&amp;type=date&amp;legend=top-left" alt="Moekotori/ECHOAndroid 的 GitHub Star 历史曲线" width="800">
  </picture>
</a>
