# ECHO 移动端 iOS 适配

目标为 iOS 15 及以上的 iPhone 和 iPad。工程使用 Flutter、Swift Package Manager 和仓库内的 [echo_platform](../packages/echo_platform/ios/echo_platform/Package.swift)，与 Android 共用页面、歌词绘制和 Echo Link 会话。具体入口见 [MAP](../MAP.md)，双端授权和验收见 [ECHO-LINK](../ECHO-LINK.md)。

## 在 Mac 上运行

从包含项目子模块的检出开始，使用已安装 iOS 平台和模拟器的 Xcode。仓库的 [iOS CI](../.github/workflows/ios-ci.yml) 使用 Flutter 3.50.1。Flutter 构建会生成 Swift 包所需的临时依赖。单独进入插件目录执行 `swift build` 不会装配 Runner。

```sh
flutter pub get --enforce-lockfile
flutter build ios --simulator --debug --no-pub
flutter devices
```

在仓库根目录执行下列命令，按提示输入已启动模拟器的设备 ID。接线检查只读取曲库、队列和订阅，创建系统输出选择器，不发起配对、播放或导入。

```sh
printf 'Simulator ID: '
read -r device_id
flutter test --no-pub integration_test/ios_bringup_test.dart -d "$device_id"
flutter run --no-pub -d "$device_id"
```

未签名的设备编译可用 `flutter build ios --release --no-codesign --no-pub`。真机运行需要在 `ios/Runner.xcworkspace` 为 Runner 配置可用的签名团队和相符的应用标识。签名、分发和商店提审未包含在工作流中。

手动运行 CI 默认只构建模拟器并执行短验。在 `simulator_check` 选择 iPhone 或 iPad 会启动对应模拟器，运行[原生通道检查](../integration_test/ios_bringup_test.dart)后关机。勾选 `device_build` 可额外编译无签名设备包。

## 短验证

```sh
flutter test --no-pub test/ios_adaptation_test.dart test/mobile_file_sources_test.dart test/library_followup_test.dart
flutter test --no-pub test/ios_echo_link_test.dart test/ios_phone_library_host_test.dart test/link_phone_presence_test.dart
bash tool/check_ios_native.sh
```

- Flutter 组件用例模拟 iOS 平台通道，覆盖 375 × 812 竖屏和 1194 × 834 横屏、关闭动效、引导导入、搜索、重复队列、外部音频与配对确认。回环服务只核对本地协议。
- [原生短验](../tool/check_ios_native.sh)在 macOS 或 Linux 上用 Swift 5.9 以上、SwiftPM 和 C++17 检查 Swift 语法、纯 Foundation 逻辑以及 PCM 处理。播客和电台使用内存样例，不会访问真实目录。
- 本轮在 Windows 检查了 Flutter 界面，在 Linux 执行原生短验。Apple SDK 编译、模拟器接线、签名、真机音频和真实 PC 联动均待验。模拟器不能替代蓝牙、AirPlay、来电与后台场景。

## 真机检查顺序

| 场景 | 操作和预期 |
| --- | --- |
| 启动与导航 | 浅色、深色首次启动，完成或跳过引导后进入首页。切换语言、关闭动效，旋转 iPad 或缩窄窗口。退出后恢复上次使用的页面。 |
| 文件与升级 | 从本机和 iCloud Drive 各选一个目录，包含专辑、同名不同内容的音频、歌词、CUE 和缺失文件。确认只复制授权选区中的可播放曲目，重复导入文件夹不新增相同副本，缺失曲目可重新关联并保留收藏与歌单。旧曲库补读标签后 ID 不变。 |
| 外部打开 | 从系统“文件”冷启动和再次打开音频。取消时不导入。确认后导入并播放，期间手动换曲或换输出时保留用户的新选择。 |
| 播放 | 从首页、专辑、搜索、带重复项的歌单点播。测试锁屏封面和媒体键、暂停、跳转、耳机拔出、重连、来电、混音和 AirPlay。手动暂停或切歌后不得被旧中断事件恢复。重启后恢复本机队列和位置，保持暂停。 |
| 片段、歌词、分享 | 设 A、B 点，保存并重开片段，拖出区间停止循环。添加、改名和删除书签。选整轨或分轨歌词，校准偏移并重启。导出歌词、分享原音频和歌词卡，检查 iPad 弹出位置。导入歌词字体后重置，确认重新跟随系统。 |
| 电台与播客 | 通过互联页搜索、收藏及收听电台。添加公开 RSS，播放单集，暂停后退出并重新进入，核对续听、播完标记和取消订阅。网络请求遵循系统传输策略，优先使用 HTTPS 地址。 |
| Echo Link | 在同一局域网确认设备地址后配对。手机暂停改变真实 PC，PC 主动切歌能回显到手机。核对前台曲库共享、双向传歌、续听和歌词。手机播放状态上报默认关闭，主动开启后再切换电脑，确认旧会话被清除。 |

文件夹导入上限为 4,096 个候选文件、20,000 个遍历项、32 层和 64 GiB 源文件总量。一次从其他应用打开最多 50 个音频文件。目录授权只用于本次读取，手选文件和重新关联不做文件夹去重。普通音频使用系统解码器，TAK 等额外解码依赖可选的 EchoCueFFmpeg。电台和播客不会覆盖本机队列存档。已导入音频存放于应用私有目录，原件留在来源位置。

Android 专用的 USB 独占、系统媒体库扫描、APK 更新及插件运行时不在这次 iOS 交付范围。网盘、媒体服务器、听歌记录上报和一起听歌仍按 [迁移计划](../PLAN.md)跟踪。
