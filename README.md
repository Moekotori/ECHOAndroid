<div align="center">
  <img src="assets/branding/echo-app-icon.png" width="96" alt="ECHO">
  <h1>ECHO Mobile</h1>
  <p>开源的本地音乐播放器</p>
  <p><strong><a href="https://github.com/Moekotori/ECHOAndroid/releases/latest">下载 Android 版</a></strong> · Android 8.0 及以上</p>
</div>

大多数手机选 **ARM64 版**（`arm64-v8a`）。通用版支持 `arm64-v8a`、`armeabi-v7a` 和 `x86_64`。如果不确定设备架构，下载文件名里不带 `arm64` 的通用 APK 即可。

已安装的版本可以在「设置 → 关于 → 软件更新」里检查更新。

## 本地音乐

在「曲库」里选好音乐文件夹，拷入新歌后下拉刷新。长按曲目可以多选，批量加入歌单。要换封面、改歌名或内嵌歌词，打开曲目菜单里的「编辑标签」。

歌词支持逐字高亮。只有逐行时间戳的歌词，也可以开启「模拟逐字高亮」。横屏时封面和歌词左右并排。双屏掌机可以从侧边菜单打开「双屏歌词」，上屏看歌词，下屏用手柄选歌。

Android 版支持 USB DAC 独占输出。接上设备后开启 USB 独占，按系统提示授权。当前的输出设备会显示在底部播放栏里。

## Echo Link

电脑上也装了 ECHO 的话，手机可以直接听电脑曲库里的歌，不用先把文件拷过来。音箱接在电脑上时，也可以让电脑播放，用手机点歌、切歌、拖进度。

两台设备连上同一个局域网，在电脑端开启 Echo Link，然后到手机的「互联」里选择这台电脑配对。搜不到时可以手动输入电脑的局域网 IP，或粘贴配对链接。

## 项目架构

Flutter 负责界面和交互。手机上的曲库和播放由各平台的原生代码管理，连接电脑用独立的 Dart 包 `echo_link`。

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

### Android 本机播放

[EchoApp](lib/app/echo_app.dart) 负责装配曲库、播放器和设备会话，[AppShell](lib/app/app_shell.dart) 负责导航。页面和控制器按功能放在 [lib/features](lib/features/)，共用控件和动效放在 [lib/design](lib/design/)。

1. [曲库页](lib/features/library/device_library_page.dart)通过 [LocalMusicLibrary](packages/echo_platform/lib/src/local_music_library.dart) 分页读取 Room 数据库。点歌时，页面把已加载的曲目和起播位置交给播放器。
2. [PlayerController](lib/features/player/player_controller.dart) 通过 [LocalPlayback](packages/echo_platform/lib/src/local_playback.dart) 发出播放命令。[Android 端](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoPlaybackChannel.kt)用 `MethodChannel` 接收命令，再交给 Media3 服务执行。服务管理播放队列和后台播放。解码、DSP 和 USB 独占输出都在原生层处理。
3. 原生端通过 `EventChannel` 回传曲目、播放状态和进度。Flutter 根据最近一次收到的位置推算当前进度，暂停、拖动或切歌时重新校准。进度条和逐字歌词共用这个时钟。

Android 复用了 [ECHOAndroid 子模块](third_party/echoandroid)里的扫描器、播放服务和 USB 音频模块。[Gradle 配置](android/settings.gradle.kts)负责引入这些模块并应用[本地补丁](android/patches/)。[iOS 实现](packages/echo_platform/ios/)使用 Swift 和 AVPlayer。

### 连接电脑

每台电脑有自己的 [CompanionSession](packages/echo_link/lib/src/client.dart)，负责配对、请求和状态订阅。设备发现和凭据存储由 [echo_platform](packages/echo_platform/) 提供。

| 在手机上点播电脑曲库里的歌 | 播放方式 |
| --- | --- |
| 选电脑播放 | 手机发遥控命令，电脑播放。手机显示电脑返回的队列和进度。 |
| 选手机播放 | 手机通过 Echo Link [获取音频流地址](lib/features/connect/pc_stream_track.dart)，由手机的原生播放器解码和输出。 |

[工程地图](MAP.md) · [Echo Link 双端验收矩阵](ECHO-LINK.md) · [迁移计划](PLAN.md)

## 开发与构建

### 快速预览

Web 和预览模式使用样例曲目。开发环境为 Flutter 3.50.1 stable、Dart 3.14。将 Flutter 的 `bin` 目录加入 PATH 后，在仓库根目录运行以下命令。

```sh
flutter pub get
flutter run -d chrome
```

外观默认跟随系统，可追加 `--dart-define=ECHO_THEME=dark` 或 `--dart-define=ECHO_THEME=light` 固定主题。

### Android 真机与模拟器

克隆仓库后，先运行 `git submodule update --init`，并通过 SDK Manager 安装 `platforms;android-37.0`、`ndk;27.2.12479018` 和 `cmake;3.22.1`。Windows 还需要在 WSL 中安装同版本 Linux NDK、Python 3 和 `make`，可用 `-PechoFfmpegWslDistribution=<发行版>` 指定 Gradle 使用的 WSL 发行版。Android 最低支持 API 26。

启动模拟器或连接手机后，使用 `flutter devices` 查看设备 ID，执行 `flutter run -d <设备ID>`。也可以通过 `--dart-define=ECHO_PREVIEW=true` 直接打开样例，然后切换到连接电脑。在 IDE 中保存文件，或在终端按 `r` 热重载。

Android 8.0、8.1 和 9 的手机及播放器按系统 ABI 选择调试包。运行 `adb shell getprop ro.product.cpu.abilist`，如果列表含 `arm64-v8a`，选 `echo-android-arm64-debug`；如果只支持 32 位 ARM 且列表含 `armeabi-v7a`，选 `echo-android-armv7-debug`。这两个包可从手动 Android CI 获取，也可在本地构建。

```sh
flutter build apk --debug --split-per-abi --target-platform android-arm,android-arm64
```

调试包的应用 ID 是 `app.echo.android.dev`，可以和正式版同时安装。

### Echo Link 调试

Echo Link 默认使用端口 `26789`。在 Android 官方模拟器里连接宿主机，填 `10.0.2.2:26789`。如果电脑端改过端口，按实际设置填写。

应用在前台读取 PC 状态，切到后台暂停监听。配对凭据按电脑地址保存在 Android Keystore 保护的存储或 iOS 钥匙串中，可用于重连。

### 静态分析与测试

```sh
flutter analyze
flutter test test/companion_session_test.dart test/link_hub_test.dart
```

## 许可证

ECHO Mobile 采用 [GNU Affero General Public License 第 3 版](LICENSE)（`AGPL-3.0-only`）。第三方代码、字体和数据沿用各自的许可证。

## Star History

[查看 Moekotori/ECHOAndroid 的交互式图表](https://www.star-history.com/?repos=Moekotori%2FECHOAndroid&type=date&legend=top-left)

<a href="https://www.star-history.com/?repos=Moekotori%2FECHOAndroid&amp;type=date&amp;legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=Moekotori/ECHOAndroid&amp;type=date&amp;legend=top-left&amp;theme=dark">
    <img src="https://api.star-history.com/chart?repos=Moekotori/ECHOAndroid&amp;type=date&amp;legend=top-left" alt="Moekotori/ECHOAndroid 的 GitHub Star 历史曲线" width="800">
  </picture>
</a>
