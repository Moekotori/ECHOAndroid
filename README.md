# ECHO Mobile

Flutter 移动端。Android 默认使用 Room 本机曲库和 Media3 播放服务，Web 和预览模式使用样例曲目。用 `--dart-define=ECHO_THEME=dark` 或 `light` 固定外观，默认跟随系统。

## 运行

本次使用 Flutter 3.50.1 stable、Dart 3.14。开发机安装 Flutter 并将其 bin 目录加入 PATH 后，在本目录执行：

```sh
flutter pub get
flutter run -d chrome
```

Android 启动模拟器或连接手机后，使用 `flutter devices` 查看设备 ID，执行 `flutter run -d <设备ID>`。也可以通过 `--dart-define=ECHO_PREVIEW=true` 直接打开样例，然后切换到连接电脑。IDE 保存热重载或终端按 `r` 更新界面。

从普通 Git 检出构建 Android 时，先运行 `git submodule update --init`，并通过 SDK Manager 安装 `platforms;android-37.0`、`ndk;27.2.12479018` 和 `cmake;3.22.1`。Windows 还需要在 WSL 中安装同版本 Linux NDK、Python 3 和 `make`，可用 `-PechoFfmpegWslDistribution=<发行版>` 指定 Gradle 使用的 WSL 发行版。Android 最低支持 API 26。

Android 8.0、8.1 和 9 的手机及播放器按系统 ABI 选择调试包。运行 `adb shell getprop ro.product.cpu.abilist`，如果列表含 `arm64-v8a`，选 `echo-android-arm64-debug`；如果只支持 32 位 ARM 且列表含 `armeabi-v7a`，选 `echo-android-armv7-debug`。这两个包可从手动 Android CI 获取，也可在本地构建。

```sh
flutter build apk --debug --split-per-abi --target-platform android-arm,android-arm64
```

在「曲库」扫描本机或选择音乐目录后点播。使用 USB DAC 时，在「我的」开启 USB 独占并完成系统授权。播放后可在迷你栏和播放面板查看当前实际输出。

在 PC 开启 Echo Link 后，手机可输入局域网 IP（裸地址默认端口 26789）或粘贴完整配对链接。Android 官方模拟器访问宿主机可使用 `10.0.2.2:26789`，实际端口跟随 PC 设置。应用在前台读取 PC 状态，切到后台暂停监听。配对凭据按电脑地址保存在 Android Keystore 保护的存储或 iOS 钥匙串中，可用于重连。调试包使用 `app.echo.android.dev`，可与原 ECHO Android 并存。

## 短检查

```sh
flutter analyze
flutter test test/companion_session_test.dart test/link_hub_test.dart
```

[工程地图](MAP.md)列出当前入口，[互联矩阵](ECHO-LINK.md)跟踪双端验收，[迁移计划](PLAN.md)记录下一阶段。

## 许可证

ECHO Mobile 采用 [GNU Affero General Public License 第 3 版](LICENSE)（`AGPL-3.0-only`）。第三方代码、字体和数据沿用各自的许可证。
