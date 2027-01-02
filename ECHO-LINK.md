# Echo Link 全量兼容矩阵

### 2027-01-02 · 歌词传送与歌单订阅

| 方向与手机入口 | PC 实现与授权 | 兼容与结果 |
| --- | --- | --- |
| 手机 → PC，歌词管理 → [导出](lib/features/lyrics/lyrics_export_dialog.dart) → 电脑 | [Dart 上传](packages/echo_link/lib/src/transfers.dart)向 `POST /echo-link/v1/transfers/lyrics` 发送 UTF-8 文本，文件名用 `X-ECHO-Link-File-Name` 百分号编码。GPUI 的 `echo-bridge/src/echo_link/companion.rs` 检查当前播放器、配对 Bearer 和会话，`transfers.rs` 等待 PC 确认另存。 | 须有 `lyricsUpload: true` 且已配对可控制。直连、只读 Bridge 和旧 PC 不展示。限 1 MiB，扩展名为 .lrc、.ttml 或 .lyrics.json。PC 选路径后不覆盖已有文件。用户拒绝、超时、撤权或切换会话时不重发。只有收到已保存回执才提示成功。 |
| PC → 手机，本机歌单 → [订阅](lib/features/library/playlist_subscription_page.dart) → 当前电脑 | 复用 [Dart 曲库接口](packages/echo_link/lib/src/catalog.dart)的 `GET /echo-link/peer/v1/catalog`。按现有会话的曲库访问授权先列歌单，再带 `parentKind=playlist`、`parentId` 分页读取歌曲。PC 的 `echo_link/peer.rs` 通过 `companion.rs` 传递 `parent.hasUnmatchedTracks`。 | 按电脑身份关联来源，连接或播放区改变会丢弃旧结果。只维护本机歌单，不向 PC 写回或下载音频。旧 PC 无缺失标记、存在不可用曲目、分页不全或本机无法唯一匹配时只追加。无版本号的来源后续同步需二次读到相同列表才允许移除，空 PC 列表保留原项。 |

[Flutter 上传契约](test/lyrics_workflow_test.dart)与[分页及取消测试](test/library_care_test.dart)通过。Windows 同一份 `echo-bridge` 测试程序在独立测试目录运行，`lyrics_upload_is_separate_from_song_transfers` 和 `echo_link_pair_control_and_revoke_over_http` 通过，覆盖回环配对、拒绝未授权与错误类型、确认保存、同名不覆盖及缺失标记。Android 模拟器另验本地订阅事务。尚未用实体手机从桌面窗口接收歌词或订阅真实电脑歌单。

### 2027-01-02 · 双向传歌、同步、投送和续听

| 方向与手机入口 | GPUI 入口与授权 | 对齐行为和兼容范围 |
| --- | --- | --- |
| 手机 ↔ PC，[传歌页](lib/features/connect/link_transfers_page.dart)和曲目菜单 | `companion.rs` 与 `transfers/phone.rs` 的 `v1/transfers/{download,upload,session,file,ack,cancel}`。播放器会话，遵守 `songTransfers`，上传由电脑确认，接收绑定设备和会话 | 一次只发送一首本机歌曲。接收前及续租时核对文件，支持单项取消。落盘后回执丢失只查询同一文件的完成记录，未确认时明确提示，保留文件。 |
| Android、iOS ↔ PC，收藏和歌单 | `sync.rs` 的 `v1/library/sync2/state`、`replace`，需要原生配对和 `collectionSync=2` | [共用回执检查](lib/features/connect/collection_receipt.dart)在写入手机前核对 PC 实际版本，发现冲突停止。旧 PC 无版本回执时核对保留状态或按顺序逐项核对。两端写入分别提交，未实现跨设备事务回滚。 |
| 手机 → PC，[本机选歌](lib/features/connect/link_song_actions.dart)和[当前播放投送](lib/features/connect/phone_handoff.dart) | `v1/phone-library`、`v1/playback/command` 的 `playRemoteStream`、`queueReplaceRemote`。原生客户端需注册共享音源，由 PC 核对来源和授权 | iOS 支持从已导入文件选歌。新增 `guardedPhoneHandoff` 时带上目标区快照并核对回执，旧 PC 保留原请求。当前播放交接等到 PC 实际进入播放状态才按原队列项暂停手机。 |
| PC → 手机 → PC，[首页](lib/features/home/home_page.dart)和[互联设备](lib/features/connect/hub/link_hub_services.dart) | `v1/playback/command`、播放区 status、queue、stream，按 `guardedQueueHandoff` 和 `guardedHandoffPause` 使用。个人状态 `v1/personal-state` 需要原生配对 | [续听](lib/features/connect/playback_continuation.dart)核对队列项、播放实例和输出选择。当前手机投出的队列可按本机 ID 和重复项位置接回，限同一共享会话、播放区和队列版本。PC 本地曲目走授权流。个人续听在本地匹配后回读目标区进度。 |

短验使用已安装 Windows ECHO、隔离曲库和 Dart 客户端，确认静音 WAV 逐字节下载、收藏写回及版本回读、PC 主动播放事件、同一队列项定位与受保护暂停、重复队列第二项投送及本机 ID 映射。新 PC 投送保护通过 Rust 解析及 Flutter 契约测试。手机原生文件落盘、PC 接收弹窗、真机双向切换及实际出声仍需双端验收。

### 2027-01-02 · 双向曲库、定位和筛选后点播

| 方向与手机入口 | GPUI 入口与授权 | 行为与兼容 |
| --- | --- | --- |
| PC → 手机，[电脑曲库封面](lib/features/connect/pc_catalog_page.dart) | `echo_link/peer.rs` 的 `GET /echo-link/peer/v1/thumb`，沿用 Player 会话或只读 Bridge 的曲库读取授权。 | [缩略图](packages/echo_link/lib/src/catalog.dart)按封面、尺寸、曲目复用，最多两路并发。快速滚动推迟读取，最后一个读者离开才取消。无需升级 PC。[模拟请求测试](test/mobile_performance_test.dart)通过，真机滚动和弱网另验。 |
| PC → 手机，[电脑曲库](lib/features/connect/pc_catalog_page.dart)搜索框的[筛选](lib/features/connect/pc_catalog_filters.dart) | `echo_link/peer.rs`、`peer/browse.rs` 的 `GET /echo-link/peer/v1/catalog` 和 `facets`。已有曲库读取权限，按 `supportsBrowse` 展示，含只读 Bridge。 | 读取年份、年代、流派、歌单及常听数量。可组合收藏、CUE、格式、采样率、位深、歌词、纯音乐、评分及附件，点已选条件切换排除。专辑可看收藏专辑，艺人可切至专辑艺人。专辑和艺人详情带 `details=1` 和当前语言，多碟专辑可按碟筛选。 |
| PC → 手机，曲目、专辑及艺人列表的[定位行](lib/features/connect/pc_catalog_navigation.dart) | 同一曲库授权，`supportsLocate` 时用 `GET /echo-link/peer/v1/locate`，携带查询、排序、筛选及专辑艺人范围。 | 支持按当前歌曲、A–Z 和随机曲目定位。按返回的零基位置只读目标页，可向前翻页。定位不写播放队列。换设备、切区、查询改变或目标歌曲已变化时忽略过期结果。 |
| 手机 → PC 点播或手机串流，[播放与续页](lib/features/connect/pc_catalog_playback.dart) | `echo_link/companion.rs`、`peer.rs`。可控 Player 同时声明 `catalogPlayback` 与 `catalogPlaybackFilters` 后接受 `POST /echo-link/v1/playback/command` 的 `playCatalog.filters`，沿用曲库公开筛选条件校验。 | 已安装旧版 PC 无新标志时，筛选点播使用命中曲目的有限队列，最多 1,024 首，预读受时间限制。无筛选时保留既有点播方式。手机续页保留筛选和重复曲目的歌单条目标识。只读设备不写 PC。 |
| iPhone → PC，打开[共享手机曲库](packages/echo_platform/lib/src/ios_phone_library_host.dart)后在电脑浏览 | `echo_link/phone/catalog_client.rs` 调用 `GET /echo-link/phone/v1/library/catalog`。手机前台共享会话与 Bearer 授权。 | 歌单保持原顺序及重复项，只返回仍在曲库内的歌曲。曲目与收藏按支持的排序码先排序再分页。合辑按专辑艺人归组，目录响应不传文件路径、同步密钥或流令牌。 |

Windows 安装版与 Dart 客户端在隔离库配对，三首静音 WAV 按格式筛选分别得到 WAV 3 首及 MP3 0 首，末曲位置 2，首字母 E 位置 0。随机定位、常听选项、收藏专辑查询、艺人和专辑详情均收到响应。新 Bridge 的 `catalog_playback_preserves_public_filters_only` 单测通过。安装版尚无新标志，未实测新版 PC 的筛选点播。手机侧验证见[曲库定位组件](test/link_pc_controls_test.dart)、[分页及新旧 PC 命令](test/paged_playback_test.dart)与 [iOS 共享回环](test/ios_phone_library_host_test.dart)。实体手机双向联动待验。

当前 Flutter 工作区共 94 项相关短测通过，覆盖手机串流续页、新旧 PC 筛选点播、跨页定位及手机共享歌单。iOS 使用模拟原生曲库和本机 HTTP 回环，未运行 iOS 原生程序。

### 2027-01-02 · 电脑本地输出（Beta，ECHO PC 未测试）

| 方向与手机入口 | PC 入口、授权与兼容 | 验证 |
| --- | --- | --- |
| 手机 → PC，互联 → 设备 → [已配对电脑](lib/features/connect/hub/link_device_page.dart) → [电脑输出](lib/features/connect/pc_output_sheet.dart)。PC → 手机由播放状态及事件回显当前选择与设备名。 | GPUI `crates/echo-bridge/src/echo_link/{wire,outputs}.rs`，v2 配对 Player 声明 `outputControl: 1`。[会话](packages/echo_link/lib/src/outputs.dart)按播放区 `GET /echo-link/v2/outputs`，用返回的 `target` 和选项 `id` 向同一路径发送一次 PUT。支持自动、系统默认和本地设备。PC 重新核对设备、授权和输出目标。投送、HQPlayer 等非本地输出提示先切回本地。直连、旧协议、只读 Bridge 隐藏入口。 | [Flutter 短测](test/link_pc_output_test.dart)验证授权、分区、状态变化、设备消失及不重发。Windows 隔离 Core 的 `echo_link_native_output_selection` 使用本机 Audio Host 验证设备枚举、第二区选择、状态回读和拒绝过期目标。未验证实体手机遥控、实际出声或双端实时回显。 |

### 2027-01-02 · PC 正在播放、歌词定位和歌单回显

| 方向与手机入口 | PC 入口和授权 | 行为与兼容 |
| --- | --- | --- |
| PC → 手机，互联设备列表、[电脑详情](lib/features/connect/hub/link_device_page.dart)及[遥控播放条](lib/features/connect/remote_mini_player.dart) | GPUI `echo_link/wire.rs`、`artwork.rs`。配对 Player 按播放区读 `GET /echo-link/v2/artwork/current`。v1 从状态中的 `artworkUrl` 只取授权 ID，通过当前连接读 `/echo-link/peer/v1/thumb`。 | [会话媒体](packages/echo_link/lib/src/playing_media.dart)在同一播放实例复用封面，切歌、切区或断开时丢弃旧结果。缩略图有本地曲目 ID 时附带 `song`，由 PC 在授权过期后重新检查可见性。封面不可用时沿用占位图。详情同时显示专辑、下一首。 |
| PC ↔ 手机，电脑详情 → 正在播放 → [歌词](lib/features/connect/pc_playing_lyrics.dart)，遥控时同步 Android 歌词组件 | `wire.rs` 的配对 Player 走 `GET /echo-link/v2/big-screen/lyrics?playbackId=…`。直连或缺少该路由的旧端凭数字曲目 ID 按曲库权限读 `/echo-link/peer/v1/lyrics`。 | 沿用 PC 已处理的 CUE 起点及时间偏移。进度跟随 PC 暂停、跳转及倍速。点行定位需有播放控制权限及当前播放实例 ID。过期实例拒绝定位，不将旧歌词套到新曲目。只读 Bridge 无遥控入口。 |
| PC → 手机，[电脑曲库](lib/features/connect/pc_catalog_page.dart)的歌单、歌单内曲目、喜欢列表 | `wire.rs` 的 v2 配对事件流含 `library.playlists.changed`，也读取状态快照的 `playlistRevision`。沿用现有曲库读权限。 | 按版本合并短时间内的多次变化，页面重新可见后补刷。读取中断时同一会话重连后补读。仅进度更新不触发重读。旧端无版本时可重新进入页面获取最新内容。 |

[相关契约和组件用例](test/link_pc_controls_test.dart)及关联短测共 46 项通过，包含歌单加载中断后版本不变的重连。Windows 安装版 ECHO 使用隔离曲库与 Dart 客户端实际配对，验证 PC 主动播放事件、封面和同步歌词、客户端定位到 11 秒后暂停、插入下一首、创建歌单和加歌后的事件与顺序读回。未连接实体手机，双端遥控、组件显示和实际出声仍待真机验收。

### 2027-01-02 · 电脑队列、曲库排序和插件遥控

对照 GPUI `7e9c92c83`，下表 PC 文件均位于 `crates/echo-bridge/src/echo_link/`。

| 方向与手机入口 | PC 入口和授权 | 行为与兼容 |
| --- | --- | --- |
| 手机 → PC，[电脑曲库](lib/features/connect/pc_catalog_page.dart)的单曲菜单、[播放队列](lib/features/connect/pc_queue_page.dart)的骰子按钮 | `companion.rs` 的 `POST /echo-link/v1/playback/command`。Player 分别声明 `queueTrack`、`randomQueue` 才展示。沿用当前直连或配对会话与播放区。 | 单曲用 `output: pc`、`trackId` 和 `next` 插到下一首或队尾，不切换手机输出。生成随机队列前确认替换，电脑从本机曲库选曲。写入失败不重发。只读 Bridge 隐藏这些操作。 |
| PC ↔ 手机，播放队列和[设备详情](lib/features/connect/hub/link_device_page.dart) | `wire.rs` 的 v2 `GET queue?clamp=1` 返回零基 `currentIndex` 和 `queueOffset`。按 `moveQueueItem` 能力通过 v2 `actions/playback` 或 v1 兼容命令移动。播放状态和事件的 `track` 可带音频规格。 | 打开队列时定位当前项，按 `queueId` 移至下一首或末尾。旧端没有索引时保留原分页，续听仍校验条目标识。编码、位深、采样率、码率只展示有效值。 |
| PC → 手机，电脑曲库的[分类排序](lib/features/connect/pc_catalog_sort.dart) | `peer.rs`、`peer/sorting.rs` 的 `GET /echo-link/peer/v1/catalog`，沿用曲库读权限。公告 `supportsSorting` 时开放排序选择。 | 专辑和歌单默认分别用 `albumOrder`、`playlistOrder`。旧端明确拒绝排序码时首屏回退到名称排序。翻页、手机串流和支持 `catalogPlayback` 的 PC 点播沿用同一排序。 |
| 手机 ↔ PC，设备详情 → [电脑插件](lib/features/connect/pc_plugins_page.dart) | `wire.rs`、`plugins.rs` 的 `GET/PUT /echo-link/v2/plugins`。仅已配对且声明 `pluginControl` 的 Player 可用。[客户端](packages/echo_link/lib/src/plugins.dart)只提交插件 ID 和启用状态。 | 未批准或处理中不能切换。202 仅表示受理，读回状态，忙时最多追加 8 次查询。离开页面、切换设备或播放区后丢弃旧结果。直连、旧端和只读 Bridge 不显示。 |

[新增契约与组件](test/link_pc_controls_test.dart)、[播放区](test/link_zone_widget_test.dart)及关联测试共 37 项通过。Windows 已编译 Bridge 测试中，队列绝对索引、播放实例和专辑兼容 3 项通过。配对测试在创建临时目录时遇到 Windows 错误 5，未执行协议断言。未连接实体手机，尚需双端验证插队与随机播放、PC 主动切歌回显及插件实际启停。

### 2026-12-26 · 手机多选加入电脑歌单

| 方向和手机入口 | PC 入口与授权 | 兼容和验证 |
| --- | --- | --- |
| 手机 → PC，[电脑歌单](lib/features/connect/pc_catalog_page.dart) → 添加歌曲 → [多选提交](lib/features/connect/pc_playlist_picker.dart) | 已配对原生会话、`playlistEditing` 和可编辑的普通歌单。GPUI `echo-bridge/src/echo_link/companion.rs` 转到 `playlist_edit.rs`，使用 `POST /echo-link/v1/library/playlist-edit` 的 `add`。按选择顺序每批至多 100 首且 JSON 不超过 16 KiB。 | 旧版和只读 Bridge 隐藏写入。设备或会话改变时停止提交，失败后保留未确认项供手动重试。[模拟用例](test/playlist_platform_test.dart)覆盖分批、部分失败、切换设备和转义后大小。尚未验证实体手机对真实 PC 的多批写入。 |
| Android ↔ PC，[收藏与歌单同步](lib/features/connect/link_collection_sync_page.dart) | 本机 [EchoLocalSync](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoLocalSync.kt) 每次读 200 项，依次取 `nextOffset`。PC 继续使用下表的配对权限与同步路由。 | 收藏和普通歌单参与同步。可先将智能歌单复制为普通歌单，该副本保留当时的曲目，不随规则变化。智能规则、独立文件歌单、文件夹和封面仅由手机备份迁移。 |

### 2026-12-26 · 歌单分页、删除和同步回执

| 方向及手机入口 | 电脑入口、授权和兼容性 | 本轮验证 |
| --- | --- | --- |
| PC → [Android 歌单同步](lib/features/connect/link_collection_sync_page.dart)及 [iPhone 歌单同步](lib/features/connect/ios_playlist_sync_page.dart) | 配对原生 Player、`librarySync`。GPUI `echo-bridge/src/echo_link/sync.rs` 的 `GET /echo-link/v1/library/sync/collections` 首次不传游标，后续用 `after` 传回上页的 `nextAfter`。每页最多 500 张，收藏仅首屏返回，末页为 null。旧版无此字段且达到 500 张时提示升级，已加载部分可用。[共享客户端](packages/echo_link/lib/src/collection_sync.dart) 在会话失效后停止翻页。 | PC 曲库测试读取第 501 张，Dart 模拟 HTTP 验证分页和旧版提示条件。Android 本地清单以 `offset`、`nextOffset` 遍历 1,001 张及收藏。 |
| Android ↔ PC，[歌单同步](lib/features/connect/link_collection_sync_page.dart) → 预览、应用 | 配对原生 Player、`collectionSync: 2`。GPUI `echo-library/src/echo_link_sync/collections.rs` 提供 `GET v1/library/sync2/state` 和 `POST v1/library/sync2/replace` 的状态和写入结果。整张删除显示设备及名称，另行确认，源文件保留。没有写入的一端核对原版本，已写入的一端核对事务内的 `revision`，旧电脑无回执时核对保留原状或计划内容。复查失败保留旧基线。 | [Flutter 模拟通道](test/collection_integrity_test.dart) 验证删除、取消和迟到变更。[Android](packages/echo_platform/android/src/androidTest/kotlin/app/echo/platform/BackupConsistencyTest.kt) 验证归档保护、时长跨秒、保留重复项和版本不符拒绝记账。单端输入、单端结果各限一万首，合并超限可改方向。 |
| 电脑遥控 → 手机点播 | 沿用已配对会话和原有串流授权。手机本地、云端及电脑串流命令失败时保留原控制目标，设备或播放区已改变时忽略旧回执。只读 Bridge 权限不变。 | Flutter 模拟播放通道核对拒绝和延迟完成。此次未在实体设备验证真实输出、配对和双向回显。 |

### 2026-12-26 · 选区、换地址与共享就绪

Windows 回环联调使用隔离曲库和本地构建的 `echo-server --local-core --console`。移动端 Dart 客户端完成 v2 配对，电脑控制台点播后收到事件，手机端发出暂停后控制台显示已暂停。两区音量和队列保持独立。第二区 56 项队列跨页移动、删除和点播末项后，第一区仍保留原来的 3 项。A、B、A 能从第三项恢复到第一项，过期交接返回 409，撤销后返回 401。普通 WAV 下载逐字节一致。同一个 24 秒 WAV 的两个 CUE 条目下载为两个独立的 12 秒 FLAC。模拟手机发布曲库时，外部地址模式返回等待回连地址。此项验证未经过实体手机、真实代理或两套物理输出。

| 手机入口 | 协议和兼容 | 定向验证 |
| --- | --- | --- |
| [电脑详情](lib/features/connect/hub/link_device_page.dart)选择播放区 | Player 声明 `playbackZones` 时才显示第二区。先核验新状态的设备和 `activeZone`，再切换控制、队列、DSP 与事件订阅。旧响应作废，单区设备仍用原地址。 | [播放区组件](test/link_zone_widget_test.dart)和[直连、配对事件及命令](test/link_interop_test.dart) |
| [设备目录](lib/features/connect/hub/device_link_directory.dart)发现电脑新地址 | 先查无凭据身份，校验设备及角色，再用原授权试连。成功且目标未变才保存新地址。失败保留旧记录，HTTPS 不降级。受限网络不开放身份查询时需重新配对。 | [新旧地址及身份不一致](test/link_hub_test.dart) |
| [共享手机曲库](lib/features/connect/hub/devices_pane.dart) | 注册及续约回执的 `needsAddress` 表示等待电脑填写回连地址，`accessReady` 为假时仍在检查。旧电脑未返回这两个字段时沿用旧状态。 | [注册、续约和等待地址](test/phone_library_test.dart)。跨网实机回连待验。 |

### 电脑曲库的乐队

| 方向及入口 | 授权与兼容 | 验证 |
| --- | --- | --- |
| PC → 手机，[电脑曲库](lib/features/connect/pc_catalog_page.dart) → [乐队](lib/features/bands/band_browser.dart)。[客户端](packages/echo_link/lib/src/catalog.dart)调用 GPUI 的 `echo_link/peer.rs` 和 `peer/browse.rs`，使用 `GET /echo-link/peer/v1/catalog?kind=bands`。 | 沿用当前设备的曲库读权限和封面凭据。仅在设备声明 `bandCatalog: true` 时显示，旧电脑不发起乐队请求，本机乐队仍可用。默认只列电脑有歌的团体，`directory=1` 查全部，`bandCategory` 用桌面分类名，`q` 查成员、角色等，`page` 从 1 开始，每页 24 条。有歌的条目用返回的艺人 ID 打开曲目，播放仍受原会话权限约束。手动标记不回写电脑。 | Bridge 的 `echo_link_pair_control_and_revoke_over_http` 验证授权、分页及分类参数。[Flutter 乐队测试](test/bands_test.dart)验证图鉴搜索和艺人跳转，[旧设备用例](test/library_tabs_test.dart)验证未声明能力的兼容行为。尚未做手机与电脑真机联调。 |

### 2026-12-26 · 移动端队列接力与收藏同步

| 方向和手机入口 | GPUI 路由与授权 | 行为及兼容 | 本轮验证 |
| --- | --- | --- | --- |
| Android、iPhone → 当前歌曲所属电脑，[在电脑续播](lib/features/connect/playback_continuation.dart) | 可控制的 Player，[客户端](packages/echo_link/lib/src/client.dart)读当前状态后发 `POST /echo-link/v1/playback/command`，由 `companion.rs`、`handoff.rs` 和 `wire.rs` 处理 | 电脑支持 `guardedQueueHandoff` 时，手机带上电脑的原始播放快照，优先用 `playQueueItem` 恢复原条目和进度。没有原条目时，`queueReplace` 传当前项及相邻的同源歌曲，最多 1024 首，保留重复项和起播索引。比对 `handoffReceipt`、播放实例和手机状态后才暂停来源。遇到冲突保留手机播放。旧版电脑沿用 Android 兼容命令或 iPhone 单曲续听。 | [模拟 HTTP 和原生通道](test/mobile_queue_receipt_test.dart)覆盖过期、回执缺失或不符、暂停、重复项及旧版。未用实体 PC 验证出声。 |
| PC → Android、iPhone，[在手机续播](lib/features/connect/hub/link_hub_services.dart) | 可控制的 Player，v1 或 v2 状态和队列页，`POST /echo-link/v1/library/tracks/{id}/stream` | 当前曲目先取得播放授权，后续按原队列版本和条目顺序分页取流。跳过无法串流的后续项并提示。iPhone 对支持受保护队列接力的 PC 使用与 Android 相同的分页流程。按实例保护的暂停还要求 `guardedHandoffPause`，仅在目标已开始播放时发出。只读 Bridge 无遥控入口。 | [队列契约](test/link_queue_handoff_contract_test.dart)及[续听回归](test/playback_continuation_test.dart)通过。iPhone 的 AVPlayer、锁屏和接力仍需 Xcode 与真机联调。 |
| 配对的 iPhone ↔ PC，[互联 → 歌单同步](lib/features/connect/ios_playlist_sync_page.dart) | `librarySync` 和 `collectionSync: 2`，`sync.rs` 中的 `GET v1/library/sync/collections`、`GET v1/library/sync2/state` 和 `POST v1/library/sync2/replace` | `favorites` 可双向同步和合并。确认前复查双方快照及参与匹配的本地文件。手机按原收藏集合校验后替换，收到 `keptExisting` 显示保留提示。 | [组件测试](test/ios_favorite_sync_test.dart)以模拟曲库和服务端验证收藏、保留提示、重新关联后拒绝旧预览。 |
| Android ↔ PC，[歌单同步](lib/features/connect/link_collection_sync_page.dart)、[个人状态](lib/features/connect/link_personal_sync_page.dart)及[手机共享](packages/echo_platform/android/src/main/kotlin/app/echo/platform/PhoneSharedCatalog.kt) | 配对同步沿用 `sync.rs` 的集合与 `v1/personal-state` 路由。手机共享沿用 `phone.rs` 和已授权手机会话。 | 共享分类、歌曲、歌词、收藏和手动歌单只取可见项。隐藏后保留本机成员关系，生成同步目标时仅保留 PC 已有的对应成员。隐藏歌曲的历史、书签、片段及歌词偏移不加入个人状态快照。 | Android 内存 Room 与临时 ZIP 在隔离测试包中验证。尚未验证实体设备上的远程媒体请求和 PC 主动回显。 |

### 2026-12-21 · Android 歌单和收藏片段

| 方向及用户入口 | PC 路由与授权 | 兼容与验证 |
| --- | --- | --- |
| Android ↔ PC，互联 → [歌单同步](lib/features/connect/link_collection_sync_page.dart) → 应用双端改动 | 配对的原生 Player，`collectionSync: 2`，`echo_link/sync.rs` 中的 `v1/library/sync2/state`、`replace`。写回前再次比较两端版本。 | [手机合并及写回](android/patches/library-recovery-sync.patch)按普通歌单中每次出现的顺序处理，单曲收藏仍去重。手机写回保留未向电脑展示的隐藏成员。旧版追加不删原歌单中的重复项。隔离 Windows 调试服务导入两首 WAV，Android 16 模拟器首次同步 A、B、A 后三项顺序一致，电脑版本保持不变。 |
| Android ↔ PC，互联 → [个人听歌状态](lib/features/connect/link_personal_sync_page.dart)，播放设置 → A–B 循环与片段 | 配对的原生 Player，`personalState`，`GET/POST v1/personal-state`。电脑端 `echo_link_sync/personal.rs` 和[手机原生适配](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoLocalSync.kt)通过 `endPositionMs` 区分范围与单点。 | 旧端没有结束时间时按单点读取。已有旧范围先存入片段库，成功后才清除对应旧记录。新片段和同起点书签可并存。电脑端读回 1–3.5 秒片段、1 秒书签及手机新增的 2–4.6 秒片段。 |

验证使用正式 Dart `CompanionSession` 与本机 Windows 调试版 `echo-server` 通信，通过独立测试包向 Android 模拟器传递同步数据，调用正式 Room 和片段存储。只读 Bridge 不开放写回。本轮未验证实体手机局域网配对、正式商店授权或实际出声。

**手机操作电脑队列的取消手势。** [电脑队列](lib/features/connect/pc_queue_page.dart)与手机队列共用[左滑移除](lib/design/swipe_remove.dart)。取消左滑不触发移除。正常松手仍由已连接会话检查 `removeQueueItem` 权限，按队列条目标识调用 PC 的 `companion.rs`，只读设备不提供编辑。未改协议和重试行为。[队列交互测试](test/queue_interaction_test.dart)在手机队列验证共用手势，PC 队列的实际增删和回显仍待双端验收。

**2026-12-20 · 手机与电脑的播放条控制目标。** [本机点播](lib/features/player/player_controller.dart)切回手机控制，保留电脑连接。点击[播放条的设备标记](lib/app/app_shell.dart)可查看两端状态、切换控制目标。切换本身不发播放或暂停命令。点电脑播放条的曲名定位到「互联 → 设备」。PC 端仍按 `companion.rs` 的 status、playback/command 及事件订阅执行，复用已配对会话和播放控制能力。只读 Bridge 不提供遥控切换，投送优先使用接收器。[Flutter 样例短流程](test/interaction_recovery_test.dart)已覆盖手机竖屏、平板横屏和空播放条的切换入口。真实手机控制 PC 和 PC 主动操作回显待双端验证。

PC 路径以下相对 D:\ECHO-GPUI\crates\echo-bridge\src\echo_link。下表定义完整交付范围，各阶段实现与验证记录在后文。旧 Android 参考版本为 `2f3cdfcf`。

| 能力和方向 | 协议或核对入口 | 完成的可观察结果 |
| --- | --- | --- |
| 手机发现 PC、手动地址、配对、重连 | discovery.rs、wire.rs、companion.rs；Android 的 docs/echo-link-direct.md | 区分可遥控 PC 与只读 Bridge；覆盖 LAN 直连、配对链接换 token、保存后重连、手动主机与端口及可达的远程地址。撤销或过期按 PC 鉴权结果处理 |
| 手机 → PC 遥控 | v1 playback/command、status、queue；v2 actions/playback、status、queue、events/ticket、events | 实机控制播放/暂停、上下首、停止、定位、授权音量、点歌/专辑、队列与续播位置；PC 侧实际执行，PC 主动操作也能回显。保留重复曲目和队列索引，重连重建当前快照 |
| 手机 ↔ PC DSP | `dsp.rs`，`GET/PUT /echo-link/v2/dsp`；Android 与 iOS 的[电脑 DSP 工作台](lib/features/connect/dsp/pc_dsp_page.dart) | 通过「均衡与电平」「音效模块」控制电脑处理。手机操作确认后，已打开的 PC 音效工作台重新读取设置。 |
| 手机浏览 PC 曲库、PC → 手机串流 | companion.rs、peer.rs、peer/、artwork.rs | MyGo 与只读 Bridge 按角色显示。搜索、排序、分页、分类与子项、封面、歌词和实际音源一致。点歌拿授权流，在手机播放并 seek；按 PC 声明处理原文件与源片段范围 |
| 手机 → PC 投送 | companion.rs 中 playRemoteStream、queueReplaceRemote；phone.rs | 投单曲、含重复项的队列和起播位置，PC 真实出声。记录格式限制、不可读媒体及切换设备行为 |
| PC 浏览和播放手机曲库 | phone.rs、phone/catalog_client.rs；手机侧 phone/v1/library 与 phone-stream、phone-art | 手机显式开启共享，PC 查询分页曲库、分类、封面、逐字歌词及原文件 Range；关闭共享后会话资源及时失效 |
| 双向传歌 | transfers.rs、transfers/phone.rs、transfers/download.rs、companion.rs | 两个方向均保存可打开的原文件，对比字节；覆盖接收目录、同名、多首、确认、取消及断线清理，再验证可加入曲库 |
| 收藏、歌单、个人听歌状态与续听 | 旧 Android EchoRemoteClient.librarySyncSession、EchoLinkTransport；PC companion.rs 已有目标为 PC 的 handoff 指令 | 覆盖预览、冲突、写回、主动续听及切换设备。普通播放 handoff 和个人状态导入分别验收 |
| Web 遥控及大屏相关互通 | wire.rs、remote/、v2/big-screen、big-screen/lyrics、artwork/current | 验证手机打开 PC 提供的入口、配对链接正确处理、事件更新、歌词时间与当前曲目一致。移动原生遥控走 Echo Link |
| Core 工作区与其他互联 | core_control.rs、core_control/；旧 Android core/connect 的系统投送、DLNA、Chromecast 及 Wi-Fi 传输入口 | 逐项登记原有用户流程、端点所属协议、方向与授权。验证连接到 Core 工作区时的实际可用能力。第三方接收器按对应协议联调，PC 遥控入口始终走 Echo Link |

Android「互联 → 设备」按 GPUI `discovery.rs` 公告的设备 ID 合并地址。系统 NSD 和本轮 mDNS 查询结果冲突时，优先采用本轮应答的地址和端口。直连和已配对会话分别读取 `companion.rs` 的 v1 状态与 `wire.rs` 的 v2 状态，授权方式不变。单次状态请求的 6 秒时限包含建连，配对链接只交换一次。

首次读取遇到临时故障时，[会话控制器](lib/features/connect/remote_controller.dart)在前台等待 8 秒后静默重试。恢复搜索时，重复公告不会让设备卡再次显示「正在连接」。先前未发现的电脑上线后可提前重试一次。定向测试覆盖地址冲突、超时后迟到的响应、重复公告、503 恢复和 401 停止重试。真实手机和 PC 的局域网连接待双端验证。

Android 在进入设备页、点选局域网电脑和提交配对链接时检查局域网权限。需要授权时，搜索、配对和投屏共用一次系统申请。拒绝后保留设置入口，返回前台重新检查。后台续连只检查权限，公网地址可独立连接。[权限用例](test/link_permission_test.dart)模拟系统回调，真机授权弹窗和厂商网络限制待验证。

Flutter 手机端手动地址首次连接失败后可点离线卡片重试。配对成功后读取状态失败时，同一会话沿用已有授权。扫码失败会显示原因，切换电脑后忽略旧连接和旧权限回调。按 GPUI `wire.rs` 的鉴权结果，401 或 403 停止自动续连，临时事件票据过期仍由会话重新申请。已发现的设备 ID 与原地址记录冲突时需重新配对，迁移不会覆盖另一台已保存的电脑。[设备目录](test/link_hub_test.dart)和[会话用例](test/remote_mode_test.dart)使用本机 HTTP 与模拟响应，扫码弹窗、真机切网及双端重连待验。

### 第一阶段后端接入

**分轨与歌词互通补充**

| 方向与用户操作 | 入口和授权 | 兼容与验收 |
| --- | --- | --- |
| PC → 手机，在手机点播 PC 歌曲 | 已配对的曲库读取或只读 Bridge。PC `peer/lyrics.rs` → [歌词装配](lib/features/connect/pc_lyrics.dart) | 保留结构化纯文本、歌手、和声、假名、备选译文与独立读音逐字。明确标注纯音乐时停止网络回退。旧文本响应仍可显示。 |
| 手机 → PC，在 PC 点播手机曲目 | 原手机曲库发布令牌，`phone/v1/library/lyrics` → PC `phone/catalog_client.rs`。[Android](packages/echo_platform/android/src/main/kotlin/app/echo/platform/PhoneSharedLyrics.kt) 与 [iOS](lib/features/lyrics/ios_local_lyrics.dart) 发送结构化行。 | 只读本机来源，不传本地路径。Android 共享使用两点校准和单曲偏移，时间已写入行和词，响应偏移为零。保留旧端文本回退。 |
| 手机 → PC，播放或发送 CUE 曲目 | [共享曲库](packages/echo_platform/android/src/main/kotlin/app/echo/platform/PhoneSharedCatalog.kt)沿用发布令牌和范围能力。[发送文件](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoSongFiles.kt)走原传歌授权与 PC `transfers.rs`。 | 播放普通分轨保留微秒范围，含显式静音或去加重的曲目用独立 WAV，不再叠加范围。发送分轨只传单曲 WAV，普通整轨仍发送原文件。iOS 已拆分的文件直接提供。 |

本轮 Flutter 与 Android 定向用例覆盖字段、分轨、选择和发布规则。仓库 TAK 样本的短段在主机 FFmpeg 上按 PCM 字节比对。未进行 PC 与手机实连、iPhone 编译或接收器出声验收。

PC → 手机重叠歌词沿用 `GET /echo-link/peer/v1/lyrics`，由 PC `peer/lyrics.rs` 发送 `endMs`、`agentId` 和 `backgroundVocals`，通过已连接曲库的读取授权进入 [手机歌词装配](lib/features/connect/pc_lyrics.dart)。旧端省略和声或行尾时继续按普通时间轴显示。Flutter 契约短验模拟 PC 响应，真实 PC 输出与手机同步待双端验收。

同一授权接口把 `alternateTexts` 的角色、语言和文字，以及 `kana` 带到手机。「播放设置」可从当前歌词提供的语言里选择译文，旧端只发单份译文时直接显示。HTTP 契约样例覆盖译文与假名，双端真机待验收。

PC → 手机沿用上述曲库读取授权，主唱和和声的分词只省略空白时，按原文对齐并保留逐字时间。正文不一致时只显示整行。[响应转换用例](test/overlapping_lyrics_test.dart)覆盖空格、和声和偏移，未改变接口及授权。

PC → 手机串流优先显示 PC 曲库返回的时间轴或纯文本，缺少内容时按手机「网络歌词」开关和曲目元数据查询。手机 → PC 共享曲库沿用 `GET /echo-link/phone/v1/library/lyrics` 和发布令牌，Android [歌词入口](packages/echo_platform/android/src/main/kotlin/app/echo/platform/PhoneSharedLyrics.kt)优先返回手动选择，其次按手机设定读取本地歌词或匹配指纹有效的网络缓存。共享请求期间只读本机已保存的歌词，偏移和授权沿用现有协议。新版歌词来源的真实双端播放待验。

Android 手机 → PC 共享曲库的本地发现和解析包含 [同名 PC 导出和方括号逐字 SPL](android/patches/word-timed-lyric-files.patch)。GPUI `phone/catalog_client.rs` 通过发布令牌读取同一歌词入口，沿用结构化行及旧文本回退。Android 定向用例覆盖文件匹配、分轨时间和逐字解析，双端播放待验。

PC → 手机的播放器遵循已授权曲库回应的 `kind: plain`，按原行顺序显示纯文本。Dart 格式短验覆盖开头像时间戳的纯文本和不带时间的多行文本，双端播放待验。

手机 → PC 串流使用已有发布令牌读取 `GET /echo-link/phone/v1/library/lyrics`。GPUI 的 `phone/catalog_client.rs` 优先将手机的结构化行送进原生歌词页，保留译文、罗马音和逐字时间。没有可用结构化行时沿用 `syncedText` 或 `plainText`，兼容仅发送文本的旧版手机。短验覆盖结构化与旧端响应，真实手机和 PC 联播待验。

**iPhone 与 iPad 适配（2027-01-02 更新）**

| 手机入口与方向 | PC 入口 | 授权与兼容 | 验证 |
| --- | --- | --- | --- |
| iPhone「互联」→ 附近电脑、粘贴配对链接或手输地址、已知设备重连 | `discovery.rs`、`POST /echo-link/v2/pair` | Bonjour 解析 GPUI 公布的 IPv4、端口和角色 TXT；按 origin 在 iOS 钥匙串存取、忘记授权。开放直连、v1 token 与 v2 配对沿用同一会话 | Flutter 组件测试模拟发现、切页取消并重新发现；协议用例覆盖配对与凭据续连。iPhone 局域网授权、钥匙串跨重启待验 |
| iPhone「互联」遥控 PC；「曲库」浏览和点歌 | Player 的 v1/v2 status、playback、queue、events 和 `v1/playback/command`；Bridge 的 `peer/v1/device`、`peer/v1/catalog` | Player 使用已授权命令与事件／轮询；只读 Bridge 仅供浏览 | 组件测试验证点歌发往 PC 和只读曲目禁用点播。本地 HTTP 契约覆盖指令、事件和只读分支。待在同一 Wi-Fi 验证 iPhone 暂停能改变真实 PC，PC 切歌能更新 iPhone；再重启手机应用验证免重新配对 |
| PC → iPhone 串流；iPhone ↔ PC 单曲续听 | `POST v1/library/tracks/{id}/stream` 取得授权源；`POST v1/playback/command` 的 `handoff` 回传到原 PC | 遥控关闭时使用 iPhone 的 AVPlayer，切曲时按当前设备授权取流，处理分轨范围。续听由用户触发 | Flutter 会话和分轨契约短验，Swift 构建、实际出声、分轨定位及锁屏待验 |
| PC 读取 iPhone 曲库，「互联 → 电脑详情 → 共享手机曲库」 | `phone.rs`、`phone/catalog_client.rs`，手机提供 `phone/v1/library`、`phone-stream` 和 `phone-art` | 前台开启 IPv4 服务，仅公开已导入曲目、艺人、专辑、流派、内嵌封面和已解析的本机歌词，使用限时授权和范围请求。流派来自 ID3 TCON、iTunes、QuickTime 或 Vorbis 标签，不分大小写归组，旧索引在启动时后台补读；`phone/v1/library/lyrics` 把带 LRC 时间戳的文本放在 `syncedText`，其余放在 `plainText`，超过 512 KiB 不提供。退到后台停止共享 | 本机回环测试检查未授权拒绝、艺人、专辑和流派下钻、按流派搜索、同步歌词、封面及 Range 字节。Swift 读取流派未在 macOS 上构建，GPUI 与 iPhone 真机待验 |
| iPhone ↔ PC 传歌，「互联 → 电脑详情 → 传歌」 | `transfers.rs` 的 `v1/transfers` 接口 | 使用已连接设备授权，手机可从本机曲库选曲并按 PC 流程确认。接收完成后登记到 iPhone 本机曲库 | Dart 传歌契约短验，Swift 文件结果字节与双向真机互操作待验 |
| PC → iPhone／iPad，系统打开配对链接 | GPUI `echo_link.rs` 的 `echo://pair`，v2 走 `POST /echo-link/v2/pair` | [UIScene 接收](packages/echo_platform/ios/echo_platform/Sources/echo_platform/IosIncomingLinks.swift)兼容冷启动和运行中打开。只在内存等待 Flutter 订阅，用户确认电脑地址后才连接。v1 令牌沿用既有流程，取消不存凭据 | [iOS 组件用例](test/ios_adaptation_test.dart)验证取消与凭据不显示。Apple 系统实际分发及重启后钥匙串重连待验 |
| iPhone／iPad → PC，「互联 → 电脑详情」的正在播放开关 | `companion.rs`，配对用 `PUT /echo-link/v2/phone-presence`，受支持的直连和旧令牌用 v1 | 只对可控 Player 且具备 `phonePresence` 的设备展示。iOS 默认关闭，换设备恢复关闭，开启后复用[同一会话](lib/features/connect/link_phone_presence.dart)。仅在 PC 公告 `phonePresenceDetails` 时补充专辑、有效时长、进度和倍速。只读 Bridge 不上报 | 已用 Dart 检查默认关闭及能力分支。iPhone 实际上报、暂停、切设备和 PC 清除待验 |
| iPhone／iPad → PC，播放页歌词管理与前台歌词共享 | `POST /echo-link/v1/transfers/lyrics` 和手机的 `GET /echo-link/phone/v1/library/lyrics` | [歌词管理](lib/features/lyrics/ios_lyrics_management.dart)仅在当前连接允许歌词上传时显示电脑目标。本地导出可独立使用。共享沿用前台手动开启和限时授权，按本机分轨及偏移输出 | Dart 分轨、偏移和共享回环检查。真机上传和 PC 逐行回显待验 |

移动端按本地 GPUI `480dcaf2` 的路由、鉴权和序列化核对，下表路径省略共同前缀 `/echo-link`。代码入口见[工程地图](MAP.md)。

| 方向与手机入口 | PC 路由与数据 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| 手机发现并连接 PC，`EchoLinkPlatform.devices`、`CompanionSession.connect` | `discovery.rs` 的 `_echo-link._tcp.local.` 和设备、角色 TXT。 `POST v2/pair` 用 ID 与 secret 换取 `clientId` 和 `accessToken` | Android NSD 识别 Player 和 Bridge。v2 grant 由 Android Keystore 加密保存。用 `LinkTarget.saved(origin)` 在原地址显式续连，401 交由调用者处理。支持 v1 token 和 PC 已开放的 LAN 直连 | 本机 HTTP 样本验证单次配对、保存接口和续连，Android 广告发现和实际重启续连待真机 |
| 手机遥控 PC 与 PC 状态回显，`CompanionSession` | `GET v2/status`、`GET v2/queue`、`POST v2/actions/playback`、`POST v2/events/ticket`、`GET v2/events`。`wire.rs` 定义请求 ID、队列条目 ID、播放实例 ID、事件快照 epoch 和 revision | 配对后使用 v2 事件。旧 token 和无 token 直连用 v1 状态、队列和允许的指令，前台轮询。原子切换播放、点歌、专辑、替换队列和 PC 续听使用 `POST v1/playback/command`。定位可绑定播放实例并保留 409，播放写指令无自动重发 | 本机 HTTP 样本验证认证、指令体、SSE 推送、旧快照过滤及重复队列曲目。Android 改变真实 PC 播放与 PC 主动回显待双端验收 |
| PC 状态显示在手机首页，底部「互联」提供连接入口 | 复用互联页的 status 和事件快照 | 成功读取后显示当前设备，断开或读取失败后收起。显式打开遥控预览可查看样例续听和 PC 曲库 | 手机尺寸组件测试覆盖未连接、样例会话和退出预览，真实 PC 状态回显待联调 |
| 手机浏览并取得 PC 音源，`CompanionSession.catalog` | `GET peer/v1/{device,catalog,thumb,lyrics,stream}`、`POST v1/library/tracks/{id}/stream`。曲库按页、类别和父项查询，原音源分轨返回 `sourceRange` | Player 支持 session 授权。只读 Bridge 使用原生直连头，发现或探测其只读身份后屏蔽遥控。调用端显式声明能处理分轨，获取音源后由播放端应用范围 | 本机 HTTP 样本验证只读角色、授权头、查询编码和音源范围。互联续播已接入 Android 原生播放器，曲库浏览页点播和真机 Range seek 待验 |
| Android 手机与 PC 单曲续播，互联页的「在手机续播」「在电脑续播」 | GPUI HEAD `08baf1e1`。手机用 `GET v1/status` 或 `v2/status` 核对播放实例，调用 `POST v1/library/tracks/{id}/stream` 取授权音源。回到原 PC 调用 `POST v1/playback/command` 的 `handoff` | 沿用已连接 Player 的会话授权。获取音源后再次读取进度，切歌、退出会话或换 PC 时丢弃未提交的续播。Media3 应用 `sourceRange`，并从分轨内偏移开始。回传只接收同一 PC 的曲目 ID。续播由用户发起，源端由用户独立控制 | `flutter test test/playback_continuation_test.dart` 覆盖最新位置、分轨、原 PC 校验与切歌取消。真机出声和分轨 seek 待验，授权 URL 到期后可重新发起续播 |
| Android、iPhone ↔ PC 队列接力 | v1/v2 状态和队列页、`playQueueItem`、`queueReplace` 和 `positionMs` | [移动端队列接力](lib/features/connect/playback_continuation.dart)按原队列条目标识区分重复曲目。支持 `guardedHandoffPause` 时在手机起播后暂停原播放实例。旧 PC 需手动暂停。 | [跨页、混合来源、回执和播放区测试](test/link_interop_test.dart)，实机切换和出声待验。 |
| 手机 → PC 按曲库查询点播 | [手机曲库与搜索](lib/features/connect/pc_catalog_playback.dart)调用 `CompanionSession.playCatalog`。PC 的 `echo_link/companion.rs` 和 `wire.rs` 在 v1/v2 status 公告 `catalogPlayback`。通过 `POST v1/playback/command` 发 `playCatalog`，`peer.rs` 校验公开分类、父项、页码、排序和歌单成员，PC 播放会话按此查询续页 | 仅已授权且支持控制的 Player。只读端不发写请求。旧 Player 复用已读页并短时预读，单次 `queueReplace` 最多 1,024 项，失败不自动重发写指令 | Flutter 模拟 HTTP 验证新旧协议和重复条目。Bridge HTTP 与临时曲库测试覆盖授权、失效成员、搜索范围和第 100 → 101 首。真实双端指令与 PC 主动回显待验 |
| PC 曲库 → 手机连续播放 | [来源请求](lib/features/connect/pc_catalog_playback.dart)经 [平台回调](packages/echo_platform/lib/src/local_link_streams.dart)继续 `peer/v1/catalog`，复用原有取流与范围授权，保留父项、排序、搜索及重复项位置 | Player 与只读 Bridge 按能力取流。切换设备丢弃旧结果，清空或换队列取消追加。不会将授权流地址写到分页游标 | Android 模拟器本地模拟音源验证延迟点击与连续三批补歌。Flutter 契约验证查询、授权路径及失效会话。实际 PC 串流、真机及 iOS 待验 |
| 手机 → PC 上一首和下一首，[遥控条](lib/features/connect/remote_mini_player.dart)、[设备卡片](lib/features/connect/hub/devices_pane.dart)、[电脑详情](lib/features/connect/hub/link_device_page.dart) | GPUI 的 `echo_link/wire.rs` 回报 `canPrevious` 和 `canNext`。[会话控制](lib/features/connect/remote_controller.dart)沿用 `companion.rs` 的 `previous`、`next` 命令和原有 v1/v2 入口。 | 已连接且具有播放控制权才能切歌。缺失方向标志、只读 Bridge、断开或正执行命令时禁用对应操作。滑动仅在会话接受指令后按设置反馈，换设备或曲目后旧手势失效。 | [模拟会话](test/gesture_cancel_test.dart)覆盖单曲禁用。另用[Android 模拟器与 Windows ECHO Server](integration_test/echo_link_remote_test.dart)验证左右切歌、暂停恢复、PC 主动切歌回显及系统振动记录。实体手机待验。 |
| 遥控模式开关（互联中心已连接设备卡片与电脑详情） | 开启时用 `playCatalog` 或旧版 `queueReplace` 在 PC 点播，关闭时在手机按页取流 | 开关归 `RemoteController` 会话所有，断开或换设备复位为关；只在设备声明遥控能力时显示。「遥控」只切换控制对象和电脑曲库的播放位置。设备页「播放到」中的投送当前歌曲是单独操作，见下文。开启后迷你栏显示电脑正在播放，播放/暂停、左右滑上下首经 `CompanionSession` 的 `toggle`/`next`/`previous` 发到电脑。手机曲库始终本机播放。点播是有副作用的写指令，不自动重发，新点播取代在途请求 | 样例会话回显点播曲目和进度。正式 Android 入口见下文，真机 PC 执行与回显待双端验收 |
| 桌面小组件遥控 PC（手机 → PC，PC 状态回显到小组件） | 不新增路由：小组件按键经 [HomeWidgetSync](lib/app/home_widget_sync.dart) 调 `RemoteController` 的 `toggle`/`skip`，即 `CompanionSession` 已有的播放写指令；显示内容取自已连接会话的 status 快照 | 只在遥控模式开启且设备声明遥控能力时接管小组件，小组件标出电脑名。按键需要应用引擎在运行，引擎分离时小组件回到本机播放。播放写指令沿用会话语义，不自动重发；小组件上的播放键只做乐观翻转，以下一次状态回显为准 | 未验收：模拟器只验证了本机播放的显示和按键。小组件改变真实 PC 播放、PC 主动操作回显到小组件，待双端实测 |
| 双向传歌，`CompanionSession.transfers` | `POST v1/transfers/download` 生成 PC 文件授权。 `v1/transfers/{session,file,ack,cancel,upload}` 管理接收、确认、取消及上传。二进制上传携带 `Content-Length` 与编码文件名 | 沿用同设备会话认证，接收由调用端声明就绪并续租。上传保留 PC 的人工确认 | 本机 HTTP 样本验证双向原始字节、大小、Unicode 文件名、会话头及确认请求顺序。Android 文件接入见后文 |

Android 系统允许在锁屏放置歌词小组件时，该入口复用桌面歌词组件的会话、授权、回显与播放按键。打开 ECHO 由系统处理解锁。锁屏组件控制真实 PC 和接收 PC 状态仍待双端实测。

### 电脑 DSP 遥控

| 方向与手机入口 | PC 入口 | 授权与兼容 | 验证 |
| --- | --- | --- | --- |
| 手机 → PC 调音及 PC → 手机回显，「互联 → 设备 → 电脑 → 电脑 DSP」 | `GET/PUT /echo-link/v2/dsp` 将控件操作交给桌面 DSP 工作台共用的播放会话。设置由电脑按输出设备保存。 | 使用 v2 配对凭据。PC 通过 `dspControl: 1` 公告支持。新版 PC 的直连或旧凭据会话引导配对，旧 PC 与只读 Bridge 隐藏入口。写指令附带读回的输出标识，输出切换后拒绝旧写入并重新读取。滑块松手提交一次，失败后可刷新确认。前台播放时约每四秒读回，空闲时可手动刷新。直通或外部输出显示当前限制。 | 390 × 844 样例与协议用例通过。Windows 隔离 ECHO Server 和 Audio Host 验证配对、31 段读回、旧会话和非法频段拒绝，以及 PCM 播放中的 EQ 修改、旁路切换和继续播放。手机连真实 PC、电脑主动修改后的手机回显和硬件听感待验。 |

「音效模块」由 PC 公告参数范围及可用模块，覆盖内置音效、压缩器、三频段压缩、去齿音、声道与空间处理、音量均衡、采样转换和已有的校正配置。手机写入成功后，PC 播放状态携带 DSP 修订号，打开的桌面工作台会读回新值。文件导入、处理链编排与独立 Core 桌面 DSP 编辑仍使用各自现有入口。

手机样例短测覆盖模块开关和参数展开。Windows 隔离 ECHO Server 验证了内置音效预设切换及开关、压缩器阈值、声道平衡、ReplayGain 的写入与读回。GPUI 编译检查通过，手机与真实桌面窗口同时打开的画面待验。

手机工作台支持固定页签、频段前后切换和点数值精确输入。写入未确认时提供重新读取操作，重试只读 PC 当前设置。

「PCM 升频」区分 PC 规划的目标、Audio Host 确认的升频速率和设备读回。共享输出、外部输出、直通、DSD 和总旁路按当前通路显示。关、48 kHz 兼容、2×、4× 和 8× 可在手机一次提交。升频预设和 FIR 目录与 PC 共用。首级和后续滤波、计算后端、重采样品质可分别调节，有权限时显示抖动和输出字长。旧 PC 缺少升频快照时沿用通用设置列表。

PCM 升频短验通过 320 × 720 手机样例倍率切换和 FIR 选取。Windows 共享输出播放 44.1 kHz PCM 时，2× 读回 88.2 kHz 规划目标且没有实跑升频速率，关闭后继续播放。Echo Link 已短验预设、滤波选择和非法滤波 ID 拒绝。独占和 ASIO 的硬件速率待验。

实时联调使用 [Flutter 正式设备页测试](test/pc_dsp_live_test.dart)连接隔离的 Windows ECHO Server。测试从已配对电脑进入 DSP 页面，依次选择 2×、4×，由另一会话读回，并核对 PC 配置落盘和 PCM 播放继续。另一会话修改 FIR 后，手机页自动更新。复验时让隔离 PC 使用共享输出播放 44.1 kHz PCM，把临时配对链接写入文件，将路径作为 `ECHO_TEST_DSP_PAIR_FILE` 传给 `flutter test test/pc_dsp_live_test.dart`。Android 真机和 GPUI 窗口同步待验。

### 手机曲库共享与投送

按 GPUI `08baf1e1` 的 `companion.rs`、`phone.rs` 和 `phone/catalog_client.rs` 核对。

| 方向与手机入口 | GPUI 契约与兼容行为 | 验证 |
| --- | --- | --- |
| PC 浏览和播放手机曲库，`CompanionSession.phoneLibrary.start/stop` | 用会话原有的 v1 Companion 鉴权 `POST /echo-link/v1/phone-library`，发送 `version: 1`、`sessionId`、`baseUrl`、`token`、`name`。约 60 秒续租，GPUI 租期 180 秒。GPUI 用发布令牌请求 `GET /echo-link/phone/v1/library/{catalog,tracks,track,lyrics}`，支持分页搜索、歌曲、专辑、艺术家、流派和对应子项。 Android 的曲目首页通过 `supportedSorts` 公告可用值，PC 在每页请求中发送同一个 `sort`，Room 在分页前应用排序。旧共享端仍可按原顺序浏览。原音频与缩略图使用 `/echo-link/phone-stream/{token}/{item}` 与 `/echo-link/phone-art/{token}/{item}`。音频支持按字节 Range，CUE 使用 `sourceRange`。歌词提供结构化时间和 GPUI 播放器读取的 `syncedText`。结束时关闭监听并 `DELETE /echo-link/v1/phone-library/{sessionId}` | 本机 HTTP 契约验证注册报文、并发开启、注销顺序和取消期间释放。Android 原生模块已编译。实际 GPUI 回连、Room 页内容、PC 解码出声和定位待双端验收 |
| 手机投送至 PC，`phoneLibrary.play/replaceQueue` | 通过同一已注册 Player 会话调用 `POST /echo-link/v1/playback/command`。单曲使用 `playRemoteStream` 和 `positionMs`。队列使用 `queueReplaceRemote`，最多 50 项，每个重复项都有独立 ID，通过 `startTrackId` 选择起播条目。更新后的 GPUI 使用 `positionMs` 在所选条目内起播，旧版默认从头播放。只读 Bridge 拒绝注册和投送 | 本机 HTTP 契约验证单曲位置、重复条目选择、音源与封面地址、分轨边界及共享停止后丢弃过期投送。实际 GPUI 播放待双端验收 |

[设备页](lib/features/connect/hub/devices_pane.dart)的「投送当前歌曲到…」与[播放页](lib/features/player/player_page.dart)的「播放到」共用 [PhoneHandoff](lib/features/connect/phone_handoff.dart)。只对已连接、可遥控且支持手机共享的 Player 提供手机本机曲目投送。首次投送须确认共享，取消不发送指令。播放页在 PC 声明 `phoneQueuePosition` 且有相邻曲目时还可投送队列。只读 Bridge 不显示该操作。

手机投送当前队列时按 GPUI `echo_link/phone.rs` 的 `queueReplaceRemote` 上限，从当前项之前最多 15 首开始，按版本向[原生队列](packages/echo_platform/lib/src/local_playback_queue.dart)读取最多 50 项。旧版返回整份队列时在手机端截取同一范围。重复曲目仍按出现位置匹配，PC 授权和命令格式保持不变。

投送期间同一会话只允许一个在途请求。准备完成后再次核对会话、队列版本、条目位置和曲目 ID，发送前读取最新进度。PC 接受后才对仍在播放或缓冲的同一条目调用原生 `pauseHandoff` 并切到遥控。切歌、换设备和重复点击不会触发旧请求的额外暂停。Android 和 iOS 均在原生暂停前复核条目。

[设备页短验](test/phone_handoff_test.dart)通过模拟会话核对遥控不投送、取消、在途切歌、重复点按和确认后暂停。万首队列中从第 8001 项投送，只发一次本机读取，返回 50 项，准备期间切歌会取消发送。[队列契约](test/link_queue_handoff_contract_test.dart)覆盖重复条目、非首项与进度。Android 模拟器上的 [AlbumQueueTest](packages/echo_platform/android/src/androidTest/kotlin/app/echo/platform/AlbumQueueTest.kt) 已核对尾页和旧版本拒绝。iOS 原生编译、真实手机和 PC 之间的播放、反向状态回显、接收端出声仍待验证。

Android 共享支持 PC 可达的手机 IPv4 地址。GPUI 的外网代理场景按现有行为需要配置 PC 回连地址。

| 补充契约 | PC 入口与手机入口 | 授权、兼容与短验 |
| --- | --- | --- |
| 手机 → PC 的 DSD 与 MQA | Android `/echo-link/phone/v1/library/catalog` 和 `/track` 暴露可播放 DSD 的源采样率、1 bit、声道数及 MQA 标签。GPUI 共享曲库读取可选字段并显示 MQA 徽标。 | 经过原共享授权。DSF、DFF 和 WavPack DSD 的 DSD64 与 DSD512 共六份单声道短样本，经原生共享 HTTP 服务核对了 HEAD、Range、整流 SHA-256 和 PC Audio Host 解码的 PCM。DSD64 的 HTTP 定位结果与读本机文件一致。DST 验证了共享类型，压缩样本的解码和配对设备出声待验。 |
| PC → 手机的 MQA | GPUI `/echo-link/peer/v1/catalog` 发布 `mqa`，手机电脑曲库页显示 MQA 徽标。 | 依已授权的目录请求。旧 PC 缺少字段时沿用原显示。 |
| 双向 CUE 边界 | `/stream` 和 `/track` 沿用 `sourceRange` 的秒数；Android 和 iOS 接收时保留到微秒，Android 原生会话继续保存微秒边界，手机提供的 CUE 区间也保留微秒。 | 流地址与分段播放仍沿用原授权和 `sourceRange=1` 兼容条件。使用 `playback_continuation_test.dart` 核对报文精度，双端实际音频输出待设备验收。 |
| Android → PC 的 BIN+CUE 点播 | PC 从手机共享曲库请求 `/track` 时声明 `cdImagePcm=1`。Android 发送 `le` 或 `be` 及 CUE 区间，PC Audio Host 按 44.1 kHz、双声道、16-bit 原始 PCM 读取 HTTP 流。 | 共享目录不逐文件探测。授权点播时先检查所选音源是否可打开和定位，旧 PC 未声明能力时返回 415。 |
| Android 共享的尾部 Range | 手机按已打开音源的长度解析 `bytes=-N`。无后缀请求继续用明确的字节偏移。 | 沿用会话授权和原始字节读取，文件不可读返回 404，无效范围返回 416。 |
| `.dsd` 与 PC → 手机的 DSD 能力 | Android 和 PC 都扫描内含 DSF 或 DFF 文件头的 `.dsd`，双向传歌名单接受该后缀。PC 曲库流对 `.wv` 的首个音频块检查 DSD 标志，Android 请求原始 DSD。 | iOS 当前使用 AVPlayer 并保守地拒绝原始 DSD，支持的普通曲目继续串流。旧 PC 未落实能力时，手机按返回的格式再验证；Android 仍支持已授权的旧版原始流回退。 |

短验使用原生 Android 共享 HTTP 服务对声明长度为 5 GiB 的虚拟音源请求末尾 16 字节，返回 `206` 和正确偏移与字节。点播协议测试覆盖授权、不可读文件和旧客户端的 BIN+CUE 拒绝。重编的 Windows Audio Host 从 HTTP 打开大小端 BIN+CUE 样本，确认源为 44.1 kHz 双声道 PCM，并解析了约 13.334 ms 的分轨区间。Flutter 互联定向测试覆盖原始 DSD 能力和旧 PC 回退。双端实机出声另验。

### Android 传歌落盘与共享保活

按 GPUI `590e5157` 核对 `transfers/phone.rs` 的 10 秒接收租期以及 `companion.rs` 和 `transfers.rs` 的文件授权、上传确认。入口见[工程地图](MAP.md)。

| 能力 | 生命周期与兼容行为 | 验证 |
| --- | --- | --- |
| 手机接收、下载和上传原文件 | 接收写盘期间每 2 秒续租，短暂失败仅重试读请求。文件原样写入，校验长度和同步后再发布，并向 PC 确认。确认丢失时调用方仍得到已保存文件。Android 10+ 使用 MediaStore 的 `IS_PENDING`。默认保存至 `Music/ECHO/Received`，用户选择下载目录或系统拒绝音频 MIME 时使用 `Download/ECHO/Received` 并保留原扩展名，停止或失败时清理未发布条目。Android 8–9 使用私有临时文件并避让重名 | 本机 HTTP 样本覆盖续租一次短暂错误、文件先于确认、确认丢失、双向原字节与授权头。实际 Android 落盘、MediaStore 同名行为、Room 重扫和真实 PC 文件校验待联调 |
| Android 手机共享在后台继续运行 | 原生 `connectedDevice` 前台服务持有 CPU 运行锁。Flutter 会话继续负责续租。通知停止操作、服务销毁或 Android 端连续续租超时会关闭监听和活动流，随后尽力注销 PC 端登记。进程终止后共享需要显式重新开启 | 本机契约覆盖系统撤销事件只作用于匹配的发布，并转为注销请求。锁屏、网络切换和进程系统回收待实机 |

### Android 与 PC 的格式互通

| 方向 | 入口、授权与兼容 | 验证 |
| --- | --- | --- |
| Android ↔ PC 原文件传输 | [手机收发](packages/echo_platform/android/src/main/kotlin/app/echo/platform/EchoSongFiles.kt) 与 PC `transfers.rs` 支持 TAK 和 `fla`、`adts`、`oga`、`m4b`、`m4r`、`wave`、`bwf`、`rf64`、`w64`、`aifc`、`asf`、`dts`。原文件名和字节随协议传递，沿用会话授权与接收确认。旧版任一端仍按其已有格式表接收。 | Flutter 传输契约通过。新增格式的真实双端传输待验。 |
| PC → Android 串流与续播 | [Flutter 授权](packages/echo_link/lib/src/catalog.dart)向 `companion.rs` 声明 `acceptTta`，PC 返回原始 TTA 流并保留 CUE 区间。旧 PC 若拒绝，通过同一设备的已授权 peer 接口获取 TTA 原音。其他平台继续由其播放能力决定是否声明。 | Flutter HTTP 测试覆盖旧 PC 的原音回退。Windows Bridge HTTP 测试覆盖新授权、分轨区间和未声明能力时的拒绝。实体手机串流待验。 |

### 双端同步与遥控补齐

PC → Android 歌单可在同步预览选择「以电脑为准 → 下载缺失歌曲」。已配对的 Player 提供曲库匹配与原文件授权，兼容旧 v2 缺少 `songTransfers` 的情况。只读设备和显式关闭传歌的电脑不显示下载入口。单曲和批量下载都排除 `canDownload` 为假的条目。只有电脑明确返回 `canDownload` 为真时才允许下载 CUE 分轨，由电脑导出单曲。手机列出唯一匹配的缺失音频，确认后下载到现有接收目录并扫描，复核双方版本后按电脑顺序写入手机歌单。已找到但有歧义的本机版本保持待匹配状态。文件下载功能要求 v2 歌单同步，旧版继续使用现有追加同步。Flutter 定向用例覆盖预览去重和 PC 候选歧义。Android 原生构建通过，真实 PC 和手机间的下载、入库、重复项及写入还待验收。

协议沿用旧 Android `2f3cdfcf` 的报文。GPUI 使用本机曲库写队列，Android 使用相同的 Room 仓库和同步计划。首次使用从「互联 → 设备 → 曲库同步」进入。每次写入前复核连接与目标 revision。

| 能力 | GPUI 与 Android 契约 | 验证 |
| --- | --- | --- |
| 收藏、普通歌单双向同步 | 配对 Bearer 调用 `GET v1/library/sync/collections`、分页 `tracks`、`POST merge`；v2 用 `GET v1/library/sync2/state`、`POST replace`。按歌曲元数据匹配本机曲库。预览显示条目变化与冲突；可用手机、电脑或追加合并。冲突返回 409。GPUI 给每份歌单保留稳定同步键，匹配不全时保守追加并保护原有成员。旧版 PC 仅支持 v1 时切换到追加。 | GPUI 测试覆盖鉴权、预览、追加幂等、重复条目、冲突和未匹配保护。Android API 36 模拟器连接本机测试端点，完成同步预览并确认样本歌单写入 Room。 |
| 双向个人听歌状态与主动续播 | 配对原生端使用 `GET/POST v1/personal-state`。交换本机音乐历史、单点书签和片段、歌词时间偏移。历史去重，匹配不确定时跳过。GPUI 向已有歌词写入 ±10 秒内的偏移，Android 沿用旧版歌词存储。部分快照无法匹配会显示数量。导入不开始播放，主动续播另外重读曲目和进度后在手机匹配本机歌曲。 | GPUI SQLite 测试覆盖旧 revision、位置、历史幂等和两种书签。Android 原生模块及 Flutter 定向用例已通过。 |
| 队列顺序与播放方式 | 依 v2 状态的 `playbackActions`、`playbackOrders` 展示，使用 `moveQueueItem`、`setPlaybackOrder`、`setPlaybackRate`。移动携带原 `queueId` 和零基目标位置，GPUI 在播放器线程验证队列版本。 | GPUI 协议编译及相关测试，实机队列改动与回显待验。 |
| 随机策略 | 手机「设置 → 播放」和播放页「播放设置」在用户选择时同步到当前已连接的 Player。[电脑详情](lib/features/connect/hub/link_device_page.dart)显示 PC 当前策略，也可直接调整。PC 使用与桌面播放菜单共用的策略，配对走 v2 播放命令与状态事件，授权直连走 v1 命令与状态轮询。连接旧版 Player 或只读 Bridge 时，仍可更改手机本机策略。 | Flutter 会话测试覆盖配对、直连、连续选择与状态回传，播放设置组件测试覆盖四种选项和设置重读。GPUI 通过四种策略的协议映射及全库随机持久化测试。双端实机待验。 |
| 手机正在播放 → PC Discord / Steam | 安卓连接到声明 `phonePresence` 的 Player 后默认上报歌名和艺人，可在设备页关闭本次上报。如果 PC 同时声明 `phonePresenceDetails`，还发送专辑；有已知时长的非直播曲目发送相对进度、时长和倍速。PC 用自己的时钟生成 Discord 时间戳，按 Steam 进度设置每五秒更新。旧端继续使用歌名和艺人。配对使用 `PUT v2/phone-presence`，允许局域网原生直连或旧令牌的 PC 走 `PUT v1/phone-presence`。切歌立即更新，播放中每 30 秒续租；暂停、关闭或断开清除，失联后最多保留 90 秒。PC 使用已有的 Discord 开关、Steam 隐私和一起听歌房间规则，普通播放时优先展示手机。 | Flutter 定向测试覆盖已在播放时连接、同 ID 曲名变化、暂停和断开期间清除。GPUI HTTP 用例覆盖两种接入、会话归属和超时；Android 16 模拟器连 Windows Core，连续点播两首本机歌曲、暂停、断开和播放中重连，Core 的手机状态逐项一致。Windows 桌面联调见下文。 |
| 配对链接、网页遥控与大屏 | Android 接收系统打开的 `echo://pair`，用户确认 PC 地址后交换授权。设备菜单可打开 GPUI v2 网页遥控及大屏，浏览器使用自身的会话。 | Android API 36 模拟器完成系统链接确认与配对。网页在本机测试端点同时回显随机和列表循环；大屏歌词和真实桌面播放回显待双端实测。 |

配对手机可在「电脑曲库 → 歌单」直接新建、改名、归档、追加歌曲、按条目移除和手动调序。GPUI 公告 `playlistEditing`，原生配对 Bearer 调用 `POST /echo-link/v1/library/playlist-edit`。写入复用桌面曲库操作、备份与更新通知。普通歌单才显示编辑入口，调序须使用手动顺序。旧版或只读 Bridge 继续提供浏览和播放。定向用例覆盖跨页的重复条目调序，真实 PC/手机写入待验。

配对 iOS 可在设备详情打开歌单同步。两端用 `library/sync2` 稳定键和快照版本核对，用户可选择以手机或电脑为准，也可合并。按标题、艺人、专辑和时长匹配手机已导入的音乐，保留歌单顺序和重复项。无法唯一匹配时保留已有文件引用并报告数量。该入口要求支持 iOS 歌单键的 GPUI，Mac 编译和 iPhone 双端实测待验。

GPUI 的本机应用与独立 Core 工作区共用 Echo Link 服务入口。独立 Core 若启用了 Echo Link，Android 使用同一配对和控制入口。本次已编译并启动独立 Core、导入隔离曲库，开启 Echo Link 时被当前环境的 ECHO Pro 权益检查拦截，未完成独立 Core 配对。`/echo-core/v1` 工作区管理使用单独的 Bearer 密钥；系统 DLNA、Chromecast 与 Wi-Fi 文件接收也走独立协议：DLNA / Chromecast 发送端已接入（见下表），系统投送待接入。Android 已接入独立的浏览器 Wi-Fi 文件接收。

| 独立功能 | Android 入口与授权 | 验证 |
| --- | --- | --- |
| 同一 Wi-Fi 的浏览器 → Android | 「互联 → 设备 → Wi-Fi 收文件」选择系统目录并授权写入。浏览器用地址和 6 位验证码建立上传会话，单文件 1 GiB，总计 8 GiB，最多 500 个文件。结束后扫描，可手动重扫。 | Kotlin 编译与浏览器资源打包通过。实体设备浏览器上传和接收目录入库待验。 |

| 方向与手机入口 | 协议与兼容行为 | 验证（2026-12-02） |
| --- | --- | --- |
| 手机 → DLNA 渲染器 / 手动 Chromecast，[互联 → 设备 → 播放到](lib/features/connect/hub/devices_pane.dart)和播放页[「播放到」](lib/features/player/cast_sheet.dart) | Android 复用旧版 ECHOAndroid `2f3cdfcf` 的 SSDP、AVTransport、RenderingControl 和手动 Cast v2。需要时从设备列表请求系统局域网权限。手机按旧版规则从当前曲起投送最多 50 首连续可发布的曲目，本机文件、封面与兼容 HTTP 音源均使用仅接收器可访问的令牌地址。可渲染的本机 CUE 分轨按单曲 WAV 提供。无法导出的片段或接收器不支持的格式给出提示。电脑曲库走 Echo Link。播放页、迷你栏与互联页回显接收端曲目和播放状态，歌词使用接收端时钟，已读到音量的设备也支持 Android 前台实体音量键。切换渲染器保留投送队列当前曲目和进度，选回本机停止投送。 | Flutter 组件测试模拟局域网授权、送出选曲、歌词、远端控制、换接收器和停止。Android 定向测试覆盖 50 首窗口、重复曲目、HTTP 来源、裁剪限制和封面令牌。[DLNA 协议回归](packages/echo_platform/android/src/test/kotlin/app/echo/platform/LanCastTransportTest.kt)经实际 HTTP 连接验证两首曲目的完整数据与 Range 结果，并验证播放、暂停、跳转、切歌、音量、停止。Android 16 模拟器确认正式入口冷启动与本机 WAV 播放，模拟器在投送前退出。SSDP 发现、实体 DLNA 功放出声和 Chromecast 待设备验收。 |
| 移动端不提供：DLNA 接收端、局域网 HTTP 串流、AirPlay | 旧 Android 与 GPUI 均无对应实现，Android 系统也不提供 AirPlay 发送；互联中心样例里的这三项已删除 | — |

### Android 正式入口（GPUI `e466898e`）

| 方向与手机入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- |
| 手机发现、配对、重连，[互联 → 设备](lib/features/connect/hub/devices_pane.dart) | 打开设备分页或设置「互联」页时 Android NSD 浏览 `_echo-link._tcp`，已连着电脑也继续搜，离屏停止；整行点一下：已配对或免授权的直接连接，离线的已保存电脑也尝试原地址，需要授权的新电脑打开配对弹层。[设备目录](lib/features/connect/hub/device_link_directory.dart)按 origin 合并发现、已保存设备与当前会话，发现原地址时重连上次使用的设备。显式断开后停止自动重连，仍可手动连接。局域网直连使用 v1 原生头，需要授权的 Player 在配对弹层粘贴电脑「复制客户端配对链接」或扫码打开 `echo://pair`，调用 `POST v2/pair`，随后以 Bearer token 访问。GPUI 没有手机发起、电脑确认的配对路由，移动端不提供配对码流程。已连接时可切换设备。401 提示使用新配对链接，凭据保存在 Android Keystore。 | Flutter HTTP 契约覆盖配对、保存和重连。GPUI 的真实 HTTP 服务通过配对与撤销契约测试。Android API 36 模拟器通过本机测试端点验证正式入口直连。2026-12-06：小米真机反馈 PC 已广播（本机 mDNS 查询收到 GPUI 应答）但列表为空，Android 改为 NSD 与 Dart mDNS 直接查询并行，NSD 解析失败重试三次；直接查询在 Windows 上对真实局域网找到 GPUI 与 macOS 两台 PC，解析用例使用 GPUI 真实应答样本。小米真机发现与重连待验 |
| 手机遥控 PC，设备页、遥控迷你栏和[电脑队列](lib/features/connect/pc_queue_page.dart) | v1 `playback/command` 与 v2 `actions/playback` 控制播放、停止、定位、切歌及允许的音量。已配对定位携带播放实例 ID，变更时处理 409。按 v2 声明对队列条目点播和移除，重复曲目以各自的 `queueId` 区分。v2 事件与 v1 轮询回显状态，队列变更后刷新当前页。只读 Bridge 隐去控制。 | Flutter HTTP 契约覆盖请求、事件及队列条目。GPUI HTTP 契约覆盖遥控与状态变更。Android 模拟器的遥控迷你栏向本机测试端点发送暂停并收到状态回显。手机指令控制真实桌面与桌面主动回显待双端验收 |
| PC → 手机浏览及播放，[曲库 → 电脑来源](lib/features/library/device_library_sources.dart)和[电脑曲库](lib/features/connect/pc_catalog_page.dart) | `GET peer/v1/catalog` 支持搜索、分页、分类和设备声明的排序。Player 从 `POST v1/library/tracks/{id}/stream` 拿授权音源，Bridge 使用 `GET peer/v1/stream`，两者都传入分轨范围。手机播放时从当前曲目开始，将已加载的后续可播曲目加入 Android 队列（共最多 16 首），后续项使用当前连接重新取得流授权。开启遥控模式时，Player 的曲库点播用 `POST v1/playback/command` 的 `queueReplace` 在电脑播放；切换设备时复位。 | Flutter 契约覆盖参数、音源范围与续播。真实出声、自动切曲、分轨定位和桌面出队列待双端验收 |
| PC 音乐文件夹 → 手机，[曲库 → 文件夹](lib/features/library/pc_library_folders.dart) | 已连接电脑的音乐目录和本机目录直接显示在同一页，以设备名分区。沿用 Player 或只读 Bridge 的会话授权。`GET peer/v1/catalog?kind=folders` 支持根目录分页和按名称搜索；点目录后用 `parentKind=folder` 和不透明的 `parentId` 查询子目录，`kind=songs` 查询目录内曲目（包含子目录）。点播沿用曲库输出模式。 | Flutter 组件覆盖 Android 原生曲库和通用曲库的同页展示、目录下钻、点播命令及断开后保留本机目录。隔离 Windows 服务验证已导入根目录、两层子目录、叶目录空列表和可播放曲目。手机真机待验。 |
| 手机 → PC 共享及投送，[设备页](lib/features/connect/hub/devices_pane.dart)、[电脑详情](lib/features/connect/hub/link_device_page.dart)、本机曲目菜单和播放页「播放到」 | 用户确认后注册共享。设备页可投送当前歌曲，播放页可投送当前歌曲或兼容队列。仅对 Player 展示。 | 模拟会话和底层 HTTP 契约覆盖，后台共享、PC 查询和实际出声待双端实测 |
| 收藏、歌单与听歌状态同步入口，电脑详情和设备菜单 | 按 v1/v2 status 的 `librarySync` 与 `personalState` 分别显示「收藏与歌单同步」和「听歌状态同步」 | 两项能力与对应路由同时加入 GPUI，未公告的旧版或只读 Bridge 不显示入口，避免进入后才报错。直连仍提示需要配对 | `flutter test test/link_hub_test.dart` 等互联用例通过，真实 PC 同步待双端验收 |
| 双向传歌，[传歌页](lib/features/connect/link_transfers_page.dart)和电脑曲库曲目菜单 | 手机显式开启接收并保活，确认后原样保存。下载落盘后尝试刷新曲库。PC 端仍独立确认手机上传。 | 契约覆盖续租、确认和原文件字节，实际双端传输和设备落盘待验 |
| PC → Android，下载后刷新本机曲库 | 沿用 PC `transfers/download.rs` 的下载授权和现有传歌会话。[单曲](lib/features/connect/link_song_actions.dart)与[批量下载](lib/features/connect/link_collection_download.dart)在手机有音频读取权限时先监听再启动 MediaStore 扫描。遇到忙碌时核对当前任务 ID，等对应任务结束后重试。单曲等请求受理，批量等本轮终态。拒绝音频读取权限时保留已下载文件。 | [Flutter 定向用例](test/local_scan_recovery_test.dart)覆盖终态早于忙碌响应、无关任务结束、快速完成及权限拒绝。PC 协议与兼容行为不变。本轮未在真实双端重验下载及入库。 |

### 手机直连网盘和服务器

来源类型按 PC `e466898e` 的 `echo-library::remote::Provider::ALL` 核对。手机可按目录浏览、点播，或按来源建立可搜索索引。PC 和手机分别授权服务。

| 方向与手机入口 | PC 入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| 网盘 → Android，［互联 → 来源］的[网盘入口](lib/features/cloud/cloud_sources_pane.dart) | PC「曲库 → 网盘」的 WebDAV、OneDrive。Google Drive 为 Android 来源 | WebDAV 和 AList / OpenList 使用目录读取权限，支持公开目录和账号密码。OneDrive 使用 Microsoft Graph，Google Drive 使用 Android Google Identity 和 Drive API，按[工程地图](MAP.md#android-网盘配置)配置。 | Android API 36 模拟器通过本地带密码 WebDAV 的连接、保存、子目录浏览和 Media3 串流。第三方网盘账号和真机待验 |
| 共享目录 → Android，［互联 → 来源 → 文件共享］ | PC SMB / SSHFS | SMB 使用 SMBJ 访问可读共享，支持流式定位。SSHFS 使用 Android 文件提供程序已挂载的目录，经系统选择器授权。 | Android 编译和来源入口通过，真实共享和挂载待验 |
| Jellyfin、Emby、Fn Music → Android，［互联 → 来源 → 媒体服务器］ | PC 远程曲库的对应来源 | Jellyfin 和 Emby 使用账号密码或访问令牌，Fn Music 使用密码和会话 Cookie。目录分页，媒体经 Media3 播放。 | Android 编译和来源入口通过，实际服务待验 |

### 手机直连 Navidrome

| 方向与手机入口 | PC 入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| Navidrome ↔ Android，[互联 → 来源 → Navidrome](lib/features/navidrome/navidrome_page.dart) | PC 远程曲库 Navidrome / Subsonic 的目录、播放与账号页 | 密码盐化认证或 API Key，保留反向代理路径，播放原音或 MP3。可读写收藏、评分、歌单、队列、书签和电台。离线副本走应用私有存储，听歌上报可查看并处理回执。旧服务端回退到按曲目 ID 的队列，大队列在手机一次最多恢复 1,000 首。 | Android 模拟器连接实际 Navidrome 0.64.2，已验来源索引与搜索、含重复曲目的歌单调序和服务器队列续播、断开服务器线路后的 FLAC 播放和已发送上报回执。书签、电台写回及 FLAC 下载通过真实服务接口短验。真机待验 |

| 方向与手机入口 | PC 入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| Navidrome → Android「离线」 | PC Navidrome 离线目录与单曲、专辑、歌单分组 | 通过系统目录选择器授权可写目录。已有副本保留原位置。按服务器顺序保存分组及重复项。共享的音频副本保留到最后一个分组或单曲下载被移除 | Android API 36 模拟器连接 Navidrome 0.64.2，完整下载三项歌单，断开服务器路线后保留顺序与重复项并播放共享目录内的 FLAC。移除分组清理独占副本并保留单独下载的歌曲 |
| Navidrome → Android「专辑／歌单」点播与添加歌曲 | Subsonic `getAlbum`、`getPlaylist` 和 `getPlaylists` | 复用来源账号和已有分页入口。点播队列一次最多装入 1,000 首，按条目位置区分重复歌曲。歌单版本变化时刷新。歌单选择器筛除只读和其他用户的歌单。 | 新版 Android 调试包在 API 36 模拟器连接 Navidrome 0.64.2，重启后载入保存的来源、两首 FLAC 和专辑。从歌单首屏点第三个重复条目，系统媒体会话进入播放并显示 65 首，当前项为索引 2。Flutter 定向用例另覆盖版本变化、只读筛选和分页失败重试。超长专辑与真机待验 |
| ZConnect → Android Navidrome 连接页、服务器账号菜单 | PC ZConnect 浏览器扩展授权 | Android 通过应用内网页完成绿联登录，再验证 Navidrome 应用账号。会话限定对应网关，允许重新授权 | 构建通过，真实 ZConnect 网关账号待验 |

| 方向与手机入口 | 服务器入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| Android → Navidrome「添加来源」 | `ping`、`tokenInfo`、`getUser` | 支持 `tokenInfo` 的服务器可从 API Key 识别账号。旧兼容服务可使用用户名校验。保留反代路径，失效 Key 显示授权错误 | Flutter 定向用例验证无用户名表单，本机 Navidrome 0.65.0 接口验证带路径的密码认证、Key 账号和失效 Key |
| Navidrome → Android「流派」 | `getGenres`、`getSongsByGenre` | 使用当前来源账号读取，流派歌曲列表继承音乐库筛选并分页 | Flutter 定向用例检查筛选参数，本机 Navidrome 0.65.0 接口验证流派和指定音乐库下的歌曲 |
| Navidrome → Android「服务器队列」 | `getPlayQueueByIndex`、`getPlayQueue` | 长队列从选中的出现位置续播，装入最多 1,000 首。覆盖长服务器队列前需确认 | Flutter 定向用例验证 1,100 首队列中重复曲目的索引和续播进度 |
| Navidrome → Android「离线」原音下载 | `download` | 显式请求 `format=raw` | 本机 Navidrome 0.65.0 开启自动 MP3 下载转码，原音下载的 SHA-256 与源 FLAC 一致。改动后的手机流程待验 |
| Navidrome → Android「离线设置」「离线搜索」 | `getStarred2`、`download`、本机已下载歌曲元数据 | 按已登录的来源账户同步收藏原音。后台同步只在不计流量的 Wi-Fi 上执行，支持单独限制手动下载。搜索含分组内下载的曲目，断网时播放同一稳定曲目 ID。 | Flutter 组件覆盖离线查询与偏好写入。Android 后台任务与 Wi-Fi 切换待真机验证。 |

Android 原生插件编译通过。手机端仍缺 PC 已有的 Navidrome 专辑与艺人资料、自动写回队列和续播书签。iOS 直连、使用 API Key 调序，以及服务端实时转码后无字节范围支持时的时间定位仍待补齐。Android 真机和真实 ZConnect 网关仍待验收。

Android 的[统一搜索](lib/features/library/unified_search_page.dart)用当前会话授权调用 PC 的 `GET /echo-link/peer/v1/catalog`，搜索歌曲、专辑、艺人和歌单。专辑、艺人和歌单沿用相应的父项入口。可只搜手机或当前电脑。关键词变更时取消旧请求，换会话时仅替换电脑结果。Player 在遥控模式下使用现有队列命令，手机播放走已授权串流，只读 Bridge 使用手机输出。电脑曲库详情继续按 `supportsSorting` 显示排序选项，文件夹保留服务端顺序。组件和 HTTP 契约短验覆盖 PC 专辑分类、仅搜 PC、断开后移除电脑结果和过期请求取消。本次真机上的新增分类、播放和回显待验收。

新增能力时记录方法、路径、角色、授权、请求响应、状态码、源码位置和双端版本。每次 PC 协议变化更新受影响行，分别记录契约检查、样本结果与双端真机结果。


### 2026-12-01 当前 GPUI 主工作区联调

GPUI 基于 `c7681ed1`，本次补丁已进入 `D:/ECHO-GPUI` 的主工作区。Windows 调试版 `echo-server` 使用隔离 SQLite 曲库和导入的 WAV，Android 模拟器使用正式设备页。下表记录本轮实际覆盖。

| 用户操作和方向 | 手机与 PC 入口、授权及兼容行为 | 实测结果 |
| --- | --- | --- |
| 手机遥控、PC 操作回显 | Android 打开系统配对链接，确认后用 v2 Bearer、播放命令和事件连接 Core。 | 模拟器点暂停，Core 的 HTTP 状态停在 53 秒。PC 控制台恢复后，Core 变为 playing，手机设备页回显暂停按钮并继续计时。此次用 ADB 端口转发。 |
| 手机调整 PC 队列与播放方式 | v2 `actions/playback` 和 v1 `playback/command`。直连依 PC 的 `companionPlaybackControls` 和动作清单展示，旧 PC 继续沿用原有控件。队列移动用含版本和序号的 `queueId`。v2 请求越界页带 `clamp=1`。 | 正式 Dart 客户端与 Windows Core 实测重复条目移动、页码校正，以及顺序、随机、两种循环、两种随机循环和智能电台七种模式的写入和回读。网页遥控实测随机和列表循环同时显示。LAN 直连以 v1 实测组合播放方式与 1.25 倍速，旧队列标识返回 409，读取个人状态返回 401。 |
| 歌单、收藏、个人记录双向同步 | 原生 Bearer 走 `library/sync`、`library/sync2` 和 `personal-state`。数据库迁移 142 为歌单分配稳定标识。已有 PC 的歌词偏移范围为 ±10 秒，超范围项计入未匹配。 | 在真实 Core 写入包含同一首歌两次的歌单并读回；旧 revision 写回返回 409。个人状态完成 HTTP 导出导入。SQLite 定向测试验证迁移、历史幂等、书签与偏移。 |
| 手机播放状态发布、PC 曲库串流及投送 | 配对手机用 `PUT v2/phone-presence` 上报、清除，成功响应为 204。手机取 PC 歌曲使用有时效的授权流。PC 接收 `queueReplaceRemote` 时识别起播条目及毫秒位置。 | 正式 Dart 客户端在 Core 上完成状态发布和清除，从导入的 WAV 得到 HTTP 206 和正确的 RIFF 文件头。投送的重复项和起播位置已有 Flutter 契约覆盖。 |

实体手机的局域网发现、锁屏共享、桌面播放手机曲目的实际出声与双向传歌落盘仍待实测。Steam 好友侧的播放状态显示也待实测。


### Android 遥控、共享曲库与手机串流

| 操作 | 正式入口与协议 | 2026-12-01 验证 |
| --- | --- | --- |
| 手机遥控 PC | 配对 Player 后在电脑曲库的曲目菜单选「在电脑播放」。v1 `queueReplace` 送到当前 PC，成功后迷你栏切到该 PC，后续遥控使用同一会话。 | Android 模拟器操作实际 Windows Core 的测试曲目后，迷你栏显示电脑名。 |
| 手机播放 PC 的歌 | 同一菜单选「在手机播放」。Player 使用授权音源，Bridge 走 peer 只读流。Media3 首曲使用刚取得的地址，后续队列项以设备和曲目标识重新取流。迷你栏跟随成功选择的输出。 | 正式 Android 调试版点播仅存在于 PC 的 WAV，Android 媒体会话报告 PLAYING、位置 4094 ms、缓冲 60000 ms。由电脑输出切回手机后，迷你栏显示手机系统输出。 |
| PC 浏览手机共享曲库 | 「互联 → 设备 → 共享手机曲库」开启后注册 `v1/phone-library`，PC 使用发布令牌调用 `phone/v1/library/catalog`。 | 实际 Windows Core 从 Android Room 曲库读回手机测试歌曲 PhoneShareCheck。关闭共享后，Core 的手机列表为空。模拟器使用 PC 的手动回连地址和 ADB 转发验证回连。实体局域网发现、锁屏保活及扬声器听感待验。 |


### Windows 桌面 Discord 与 Steam 活动实测（2026-12-01）

Android 16 模拟器使用正式播放器，直连 Windows 调试版 `echo-gpui.exe` 的隔离测试曲库。本次启动的是安装在 PC 上、已登录的 Discord 和 Steam。Steam 使用 ECHO 的 App ID 5105090；通过 Steamworks `GetFriendRichPresence` 回读当前账号。

| 操作 | 实际结果 |
| --- | --- |
| 手机播放带标签的 4 分钟 FLAC | Discord 自己的个人资料卡显示「正在听 ECHO」、歌名、艺人、专辑和计时条；截得 03:36 / 04:00。Steam 的 title、artist、details、status、steam_display 回读与手机曲目一致。 |
| 从手机定位 | Steam 进度从 1:05 跳到 2:45 / 4:00，同一时间 Android 媒体会话为 167355 ms；Steam 按桌面五秒分档显示。 |
| 切歌、暂停 | 两个桌面客户端跟随切歌。暂停后 Discord 个人资料移除手机活动；Steam 原有空闲状态恢复，手机歌名、艺人与详情均已清空。 |

新手机仅向声明 `phonePresenceDetails` 的 PC 发送扩展信息。时间戳由 PC 按相对进度和倍速计算；无可靠时长的直播沿用文字卡。测试覆盖当前登录账号的个人资料与 Steam 客户端回读，异地好友视角未测。

### 多设备活动选择与 Steam 模板

每个发布会话独立续租，PC 优先显示最近开始播放或换歌的手机。后台心跳、定位和倍速调整只更新该手机自己的记录；当前手机暂停、清除、授权失效或租期到期后，回退到仍在播放的上一台手机。没有有效手机时恢复桌面活动。授权和发布标识共同限定清除操作，最多保留 32 份有效记录。

Steam 手机卡使用 PC 的播放模板、轮换、分帧、打字机、前缀和字段开关。歌名、艺人、专辑、进度和已知的非 1× 倍速由手机提供；未上报的 PC 输出或曲库字段留空。模板轮换和五秒进度各自到期时刷新。

Windows 桌面实测使用两个独立 Dart Echo Link 会话模拟两台手机。A 播放后 B 接手，A 的续租和定位没有抢回 B 的显示；B 暂停后 Steam 与 Discord 恢复 A。Steam 开启自定义播放模板并隐藏艺人后，持续的 SDK 会话回读到 `RPC / Link test A / Windows check`，artist 为空，details 保留 A 的 1.5× 与 2:10 / 4:00；两台暂停后恢复 PC 空闲状态。本轮未使用两台实体手机。

### DSD512 原文件双向传歌与 Android 串流

手机发往 PC 走 `v1/transfers/upload` 并经 PC 确认，手机拉取 PC 文件走 `v1/transfers/download`，PC 主动推送走接收会话的 file / ack。新手机建接收会话时在 `maxFileBytes` 声明上限，当前双端支持单文件 64 GiB。PC 主动发往未声明上限的旧手机仍按 1 GiB 处理。大文件处理使用 64 位长度、流式读写和按大小计算的时限。Android 检查可用空间，Android 11+ 在下一次启动时清理本应用接收目录中未发布的中断文件。中断的传输可重新发起。

| 文件与方向 | 字节数 | Windows Core ↔ Android 16 模拟器实测 |
| --- | ---: | --- |
| 立体声 DSD512 DSF，PC → 手机 → PC | 67,739,740 | 手机从 PC 曲库下载，扫描后从手机的曲目菜单回传。三处 SHA-256 一致。 |
| 立体声 DSD512 DFF，PC → 手机 → PC | 67,737,730 | 三处 SHA-256 一致。Android 系统拒绝 DSD 音频 MIME，本次使用公开下载目录并保留扩展名。 |
| 立体声 DSD512 DSF，PC 主动推送 → 手机 | 1,095,098,460 | 手机接收后确认已保存，PC 收到完成应答。手机落盘 SHA-256 与源文件一致。 |

样本的 DSD 位流采样率为每声道 22,579,200 Hz。测试使用隔离生成的样本；12 秒样本在测试机的扫描规则中允许短曲。另用 9 GiB 声明长度验证新旧接收端协商，没有传送 9 GiB 或 64 GiB 的整文件。

手机请求播放流时显式声明 `acceptDsd`。新版 PC 签发原始 DSF / DFF 授权，保留 HTTP Range 和分轨信息；旧版 PC 若拒绝 DSD，手机尝试其已授权的 peer 原始流。两种容器的尾部 Range 均已比对，Android 播放路径报告 PLAYING。USB DAC 的原生 DSD512 或 DoP 实际输出未在此流程验证。

## 一起听歌

Steam 版 ECHO 的「一起听歌」使用独立的 Listen Together v1 会话。房主从桌面共享当前播放的音频，Android 在「互联 → 设备 → 一起听歌」收听。两端无需预先配对或拥有同一首歌。房主控制播放、暂停和切歌。手机单独调节收听音量，可离开页面继续听，或在房间页退出。

| 方向 | PC 入口 | 手机入口与授权 | 兼容行为 |
| --- | --- | --- | --- |
| Steam 局域网房主 → Android 听众 | 一起听歌 → 局域网 → 创建局域网房间 → 复制邀请码，开启共享 | 在同一局域网粘贴完整的 `echo-listen:` 邀请码。仅尝试邀请内列出的局域网地址，使用随邀请提供的证书验证 `echo-listening.local`，首次握手提交房间 ID 和邀请凭据。 | 根据房主的节目代次接收实时 Opus 音频。离开局域网房间会断开；短暂掉线使用恢复凭据重连。 |
| Steam 服务器房主 → Android 听众 | 一起听歌 → 服务器 → 建房并共享 | 输入服务器地址、使用桌面默认服务器或粘贴邀请码。支持服务器密码、公开房间列表和加锁房间。 | 要求服务支持 v1 固定 256 kbps Opus。手机本机播放可以接管输出；回到房间可继续听。 |
| Steam 好友空间 | Steam 登录与好友大厅 | 手机收到此类邀请时提示房主改开局域网或服务器房间。 | Android 无 Steamworks 房间身份；本次提供 Android 听众角色。 |
| Android 局域网房主 → Android / PC 听众 | 手机「互联 → 设备 → 一起听歌 → 手机开房」创建私有房间，分享邀请码或二维码。 | 同一 Wi-Fi 的 Android 可在相机支持打开 ECHO 链接时扫码入房，PC 可粘贴邀请码。房主使用系统输出和 Opus 编码器，最多六台设备。 | 原生回环验证 TLS 握手、节目状态与二进制帧；实体设备实际声音待验。 |

协议入口为 GPUI 的 `crates/echo-bridge/src/listening/{protocol,session,lan}.rs` 与 `lan/{peer,transport}.rs`。Android PCM、MediaCodec、音频焦点和前台通知由 ECHOAndroid 的 `core/listening` 负责。

验证记录（2026-12-01）：Windows 使用 GPUI 的真实局域网房主实现和 Steam 26.12.01 的 Windows 音频宿主，Android 模拟器通过一次性测试应用调用本项目同一原生收听引擎。桌面确认第二名成员入房；手机收到测试曲名、播放状态和 Opus 音频，桌面暂停后手机状态变为暂停，恢复后重新进入接收状态。Flutter 房间页与设备入口用例及 14 个 Android 会话、套接字、音频包和缓冲用例通过。服务器房间覆盖协议用例；公网服务器、实体手机扬声器和两端声学时差尚未实测。

整包复验（2026-12-01）：关闭样例模式构建 Android 调试 APK，由 Android 16 x86_64 模拟器从「互联 → 设备 → 一起听歌」进入。Windows 房主使用 GPUI 房间实现与 Steam 26.12.01 音频宿主。两端完成了局域网邀请码入房、服务器目录选择加锁房间并输入密码、曲名回显、播放、暂停、恢复及离房。服务器音频用独立中继在本机验证；整包另行连接了桌面默认公网服务器并成功读取房间目录。两个房间都从 Android 媒体输出录制验证：播放和恢复各有 32 个连续的 100 毫秒窗口含 330 Hz 测试音，暂停时全部为静音；桌面也观察到手机成员加入和离开。

复验修正了原生 AudioTrack 缓冲的单位换算：以 3 个 20 毫秒 PCM 包与系统最小缓冲取较大值。此前申请的缓冲可达 19.2 秒，界面已显示接收时仍可能没有声音。上述录音不测量端到端声学时差。


### 小米 15 Pro 旧客户端兼容性记录（2026-12-01）

普通整曲的 `POST v1/library/tracks/{id}/stream` 响应省略 `sourceRange`。CUE 或片段才返回包含 `startSeconds` 与可选结束值的对象。已发布的 Android 26.11.9 会把出现的 `sourceRange` 当作对象读取；返回 JSON null 会导致手机能够浏览曲库、点歌却失败。Windows HTTP 回归用例分别检查整曲键缺席及分轨范围。

下列记录包含旧版 Kotlin 客户端和独立网络探测，不能作为 Flutter 串流或共享通过的依据。实测使用小米 15 Pro（Android 17）与 Windows ECHO 的现有曲库，经同一局域网 Wi-Fi 连接。手机读取 26,931 首歌、10,254 张专辑和 4,906 位艺人，检索 `404` 得到 59 项，歌曲第二页和 500 项电脑队列的第二页均为 50 项。手机调试版完成遥控暂停和恢复；已安装的 Android 26.11.9 在修复后的 PC 上重新点播此前报错的同一首歌，系统媒体会话进入 PLAYING，定位后暂停在 83,523 ms。此时 PC 保持停止且原队列仍为 500 项。反向共享通过桌面切换至手机来源、实际读取手机曲目列表验证。测试后桌面恢复本机来源。


### 2026-12-26 · Android 遥控条与 Windows ECHO Server

[Android 集成测试](integration_test/echo_link_remote_test.dart)从正式入口启动，检查未开启预览模式，使用一次性 v2 配对和真实的播放队列。Windows 端使用 GPUI 工程构建的 ECHO Server 和 Audio Host，在独立数据库里导入 A、B、C 三段静音 WAV。通过 ADB 端口转发连接，未使用个人曲库。

- Android 排队播放 A。PC 控制台暂停后，Android 的播放按钮切换到可恢复状态。Android 点恢复，Windows 控制台确认 A 继续播放。
- Android 左滑两次，Windows 依次播放 B 和 C。取消手势后仍是 C。关闭按键振动再向右滑，Windows 返回 B。
- PC 主动执行下一首，Android 遥控条自动显示 C 和播放状态。测试先检查页面和会话，再读取独立快照。
- Android 振动服务在默认切歌、取消滑动、关闭按键振动以及 PC 主动切歌时分别新增 0 次反馈，开启滑动切歌振动后新增 1 次。点按播放按钮另计 1 次。
- PC 队列和电脑曲库各核对三首无艺人标签的曲目，中文页面均显示「未知艺人」。
- Android → PC 定位从[设备详情](lib/features/connect/hub/link_device_page.dart)进入。已配对且具有遥控权限时，[客户端](packages/echo_link/lib/src/client.dart)调用 GPUI `echo_link/companion.rs` 的 `seekTo`，传入 `positionMs` 和可用的 `playbackId`。手机用会话、输出区和 `wire.rs` 返回的播放状态校验手势。没有 `playbackId` 时仍核对 `currentQueueId`、曲目和时长。旧版缺少两种标识时无法可靠区分完全相同的连续条目。旧版回退仅验证了[控件用例](test/animation_performance_test.dart)。
- Android 排入 A、A、C，在第一条 A 预览 33 秒时，PC 主动切到第二条 A。手机收到新队列项后松手，Windows 实测第二条 A 位于 0.8 秒。手机暂停后，系统取消和第二指介入均保持 1.2 秒，点按进度条中点准确定位到 22.5 秒并保持暂停。这 6 步均未新增触感事件。合计 14 个播放检查点和 2 个列表页面，见[逐项记录](docs/feedback-2026-12-26.md)。
- 以上在 Android 16 模拟器和 Windows 原生进程之间通过。实体手机震感、Wi-Fi 发现、PC 桌面窗口交互和实际听感不在此次验证范围内。

在 Windows 工程已有调试版 `echo-server.exe` 和 Audio Host 时，从移动端仓库运行 `python tool/verify_echo_remote.py --serial <测试设备序列号> --pc <GPUI仓库目录> --out build/remote-check`。使用未安装 `app.echo.android.dev` 的测试设备，开启系统触感。验证工具在临时目录生成测试曲库，结束时关闭测试服务并移除端口转发。输出目录保留截图、测试日志和 `steps.json`。

### Flutter 安卓真机与 Windows 大曲库（2026-12-02）

[真机集成测试](integration_test/echo_link_device_test.dart)从本仓库 `lib/main.dart` 启动，断言 `EchoApp.preview == false`，使用正式设备会话、曲库页面与 Android 播放器。小米 15 Pro / Android 17、包名 `app.echo.android.dev`，通过 Wi-Fi 访问 Windows ECHO。

| 操作 | 本轮 Flutter 结果 |
| --- | --- |
| 浏览、搜索与点播 | PC 曲库返回 26,931 首歌，查询 `404` 返回 59 项。点击实际 Flutter 曲库搜索结果后，Android 原生媒体状态回报选中的 PC 曲目 ID 并开始播放。 |
| 定位、切歌和暂停 | 原生状态确认定位到 104,475 ms，下一首切换至不同的 PC 曲目 ID，并在手机端暂停。PC 仍停止，原曲目与 500 项队列的版本保持一致。 |
| 共享注册与重连 | 使用本仓库的 Android 曲库发布实现，Windows 接受共享注册。随后手机关闭共享、断开并重新连上同一 PC。PC 窗口实际打开此次 Flutter 共享曲库仍待独立核对。 |

指定可达的 Player 地址和至少有一首可播曲目的查询，运行 `flutter test -d <安卓设备> --dart-define=ECHO_PREVIEW=false --dart-define=ECHO_TEST_PC=http://<PC地址>:<端口> --dart-define=ECHO_TEST_QUERY=<查询> integration_test/echo_link_device_test.dart`。测试会点播到手机。要验证 PC 音量回显，可显式传入 `--dart-define=ECHO_TEST_REMOTE_VOLUME=true`，测试后恢复原值。

使用隔离 Windows 曲库验证 PC 主动点歌时，额外传入 `--dart-define=ECHO_TEST_PC_TRANSPORT=true` 和 `--dart-define=ECHO_TEST_PC_ORIGINATED_PLAY=true`。测试输出 `ECHO_FLUTTER_PC_READY <曲目 ID>` 后，在 Windows ECHO Server 控制台执行 `play <曲目 ID>`。测试等待手机「互联」显示曲名和播放状态，再从手机暂停和恢复。将一次性 v2 配对链接作为 `ECHO_TEST_PC` 时，同时验证初次配对和再次连接时沿用配对凭据。

Android 模拟器经 NAT 访问 PC 时，可传入 `--dart-define=ECHO_TEST_PHONE_SHARE=false` 运行其余流程。共享真机验证使用同一局域网，PC 的 LAN 共享注册要求手机公告的 IPv4 与实际连接来源相同。

### Flutter 电脑曲库滚动和点播封面（2026-12-02）

Flutter 的[电脑曲库](lib/features/connect/pc_catalog_page.dart)滚动接近已加载末尾时，通过现有授权会话继续请求 `GET peer/v1/catalog`。曲目封面通过会话内限并发的 `GET peer/v1/thumb` 加载，并用于手机点播后的迷你栏和播放页。曲库缺少封面时照常播放。选中曲目成功后由迷你栏回显，后续曲目的串流授权失败时继续点播已读取的部分。

小米 15 Pro 与 Windows Steam ECHO Pro `26.12.01-b1` 在局域网实测连续滚入电脑曲库第三页。原先仅列表有封面的 Duca 曲目在新版迷你栏和播放页显示了相同封面。随后从第三页连续点播两首，Android 媒体会话报告两个不同曲目进入 PLAYING，迷你栏更新封面，界面未弹出成功提示。定向 Widget 用例另覆盖末页停载及后续曲目授权失败。

### Android 真机和隔离 Windows 曲库回归（2026-12-02）

小米 15 Pro 使用 `app.echo.android.dev`。Windows Steam 原曲库保留，另启动隔离 Windows `echo-server`，仅导入两首测试音频。31 项 Flutter 定向用例通过。ARM64 调试包构建成功并安装到真机。

| 用户操作 | 入口、授权与结果 |
| --- | --- |
| 直连、重新配对和切设备 | 手机「互联」用 v1 局域网直连或通过 `POST v2/pair` 配对。真机接收深链、确认、重开后继续连接；直连角色的同步请求返回 401。修正旧详情在新会话到来后显示错设备、离线状态仍标为连接，以及配对成功弹出「正在连接」和提示含完整链接。回归覆盖旧页面、离线和直接连接。 |
| 遥控与双向续播 | 真机在隔离 PC 上定位到 18 秒，恢复、暂停，PC 状态读回 19 秒。PC → 手机交接后原生媒体会话从 19 秒开始；手机 → PC 后实际 PC 播放测试曲目。Android 冷启动后从首页续播，原生会话在 26.975 秒恢复，手机仍使用保存的配对。明确断开后不自动重连。隔离 PC 的 v2 实测另覆盖音量、1.25×、循环、队列和事件快照。 |
| 曲库同步与个人状态 | 隔离 PC 原生配对接口实测同歌两次写回、读回与旧版本写入 409，本机样本歌词偏移 120 ms 写入并读回。手机同步页面最终写入尚未在真机复查。 |
| 投送与共享 | 配对 API 用临时手机音源注册，Windows 实际打开音频并从 13.25 秒播放重复队列。注销后拒绝新投送。本轮接口验证使用模拟手机音源。 |
| 传歌和其他入口 | 隔离 PC 下载授权的 FLAC 原始文件 SHA-256 一致。手机版对旧 PC 的 `audio.ext` 文件名用安全化曲名保存，文件扩展名保留，并有契约用例。网页遥控和大屏 HTTP 入口返回 200，浏览器实际操作及真机主动收发仍待验。 |


### Flutter 安卓模拟器补验收（2026-12-02）

Android 16 x86_64 模拟器安装本仓库以 `ECHO_PREVIEW=false` 构建的 APK。PC 使用 Windows ECHO Core 的独立曲库。Flutter 控制器发送播放、暂停、恢复，PC 状态回读一致。音量由 75 调到 76 后还原到 75。手机点电脑歌曲，定位约 20 秒、切下一首并暂停，PC 保持停止。Flutter 的共享注册和断线重连已回报成功。PC 经模拟器的 ADB TCP 转发，实际从 Flutter 发布的曲库搜索到 `FlutterPhoneVerify`。

初次集成测试发现嵌入电脑曲库的列表材质断言，已加透明 Material。修复后一次测试走过遥控、手机播放和音量步骤，随后被模拟器媒体读取权限拦住。本轮完整回归的后续构建遇到 Android 原生源码补丁应用失败。集成测试未标记全绿。

### 手机连接与网页入口回归（2026-12-02）

| 方向与手机入口 | PC 入口 | 授权和兼容行为 | 验证 |
| --- | --- | --- | --- |
| 手机 → PC，已保存设备重连 | `GET v1/status` 或 `GET v2/status` | 从原地址对应的系统存储重新读取凭据。第一次读取失败后可以在原会话重试，单次配对链接维持原有交换行为 | Flutter 契约覆盖凭据暂缺后在同一会话重试和并发合并 |
| 手机 → PC，重启应用后自动续连（2026-12-03）。应用回到前台即连，不需要打开「互联」 | `GET v1/status` 或 `GET v2/status`；PC 的端口、设备 ID 和已配对客户端保存在 Echo Link 配置里，重启后沿用 | 手机按保存的原地址和凭据直接续连上次的电脑，不等局域网发现。电脑暂时不在线时保留会话，每 8 秒静默重读，界面显示离线；电脑出现在局域网时立即重读。401 才提示重新配对。显式断开或关闭「自动重连上次的电脑」后不续连。原地址连不上时搜一轮局域网（回到前台仍未连上时再搜）；PC 换了 IP 或端口时按 TXT `deviceId` 认出同一台，把保存记录和配对凭据搬到新地址后续连，不用重新配对，设备列表也并成一行（2026-12-06）。设备 ID 来自未认证的 mDNS 公告，信任边界与按原地址续连相同 | `flutter test test/link_hub_test.dart` 覆盖无发现续连、显式断开后不续连、电脑后上线时原会话连上、换地址后带凭据续连与列表合并。Android 与 iPhone 真机的进程重启、PC 重启后续连待验 |
| 手机 → PC，电脑详情中的网页遥控和大屏 | `GET /echo-link/v2/remote`、`GET /echo-link/v2/big-screen` | Android 与 iOS 用系统浏览器打开同一地址，由网页按 PC 配置鉴权 | Flutter 模拟系统通道核对两个地址和打开失败的返回值。真机浏览器待验 |
| PC → 手机，传歌页的接收、取消与重新开启 | `GET/DELETE v1/transfers/session`，租约失效返回 `410 song_transfer_session_unavailable` | 沿用原 PC 的会话授权。租约到期后恢复接收入口，手动结束时取消该会话尚未完成的轮询和接收 | Flutter 组件验证到期后能重开，回环 HTTP 验证结束后中止在途轮询。双端真机待验 |
| 手机 → PC，电脑详情的传歌及投送选曲、曲目和播放页菜单 | `POST v1/transfers/upload`，`POST v1/playback/command` 的 `playRemoteStream` 或 `queueReplaceRemote` | 沿用打开选曲或菜单时的 PC 会话。期间切换电脑会取消尚未提交的操作，用户可从当前电脑重新发起 | Flutter 组件验证旧发送操作在打开本机文件前退出。实际双端传歌和投送待验 |

### Echo Link 定向复验（2026-12-03）

Flutter 基于 `edfa373` 的开发工作区。Windows 使用隔离曲库的 12 月 2 日 `echo-server` 调试构建及 Steam 安装中的 Audio Host。曲库只导入两首测试音频，未写入 Steam 原曲库。

| 场景 | 本轮结果 |
| --- | --- |
| Flutter 组件及协议 | 54 项通过，覆盖已保存设备重连、只读 Bridge、切会话取消、队列交接、音源格式回退、手机共享及传歌确认。Windows Bridge 已编译的 3 项 Echo Link 定向测试和 Node SDK 的 1 项契约用例通过。 |
| Windows Echo Link HTTP | 新配对与状态事件通过。Windows 实际播放含重复曲目的三项队列，定位到 7 秒，修改音量、倍速和循环后读回一致。FLAC 授权下载与原文件 SHA-256 相同。同步写入并读回含两个重复项的歌单，旧版本写入返回 409，歌词偏移 120 ms 写入并读回。测试手机音源可投送重复队列并从 13.25 秒起播，撤销共享后拒绝再次投送。 |
| Chrome 网页遥控和大屏 | 一次性配对成功，刷新页面继续连接。Windows 主动播放回显到网页，网页暂停使 Windows 状态变为暂停。Windows 定位后大屏切换到对应的 LRC 行，切歌后显示新曲目。 |
| Flutter 电脑 DSP 页面与 Windows | 另跑 1 项连接真实 Windows 服务的组件测试。44.1 kHz 音源的 2×、4×配置分别读回 88.2 和 176.4 kHz 目标值。Windows 侧从 ECHO FIR 改为 Standard 后页面刷新，当前输出报告不兼容且无实际升频速率。 |
| Android 16 模拟器与 Windows | 空白模拟器可访问隔离 Windows 的 Echo Link 网页入口。修正歌单导出调用的 DAO 后，Kotlin 编译通过，APK 随后在 `:app:mergeLibDexDebug` 阶段被 D8 的 `core:playback` 内嵌类缺失错误拦住，当前工作区的双端集成用例未执行。 |

实体 Android／iPhone 的局域网发现和重启重连、手机双向传歌与落盘、手机同步页面确认、手机实际投送和双向接力，仍需按真实设备流程验收。

### Echo Link Windows 联调复验（2026-12-06）

Windows 使用 Steam 安装目录的 `echo-server.exe` 与 Audio Host，只导入两首样本到隔离曲库。浏览器和 DSP 工作台的复验使用 Windows 调试服务与隔离配置。

| 场景 | 实测结果 |
| --- | --- |
| Flutter 与 Bridge 定向用例 | 本次 Flutter 工作区 55 项通过，覆盖连接与重连、换地址、只读角色、队列接力、传歌确认和 DSP。12 月 4 日已编译的 Windows Bridge 测试程序通过 7 项 Echo Link 用例。 |
| Steam 安装版 Windows 服务 | v2 配对和状态事件正常，直连同步被拒绝。重复曲目保留在队列中，定位至 7 秒，音量、倍速和循环读回一致。FLAC 与 WAV 串流返回 HTTP 206，FLAC 抽查的 4,096 字节与原文件一致，授权下载的整首 FLAC SHA-256 相同。重复曲目歌单同步成功，旧版本写入返回 409，歌词偏移 120 ms 写入后读回。Windows 播放模拟手机端的重复投送队列，从约 13.25 秒开始，撤销后拒绝再次投送。 |
| Android 16 模拟器与 Steam 安装版 Windows 服务 | 正式 Flutter 应用通过 1 项集成测试。使用 v2 配对后，Windows 控制台点歌使手机「互联」更新曲名和播放状态，手机暂停和恢复后 Windows 状态一致。音量从 20 改为 21 后恢复。手机曲库搜索匹配两首，点播后 Media3 定位到 22,568 ms、切到下一首并暂停，PC 曲目与队列版本保持一致。手机断开后用原地址重连，沿用 v2 凭据。 |
| 手机共享与实体设备 | 模拟器经 NAT 的共享注册返回 HTTP 400。上面的集成测试使用 `ECHO_TEST_PHONE_SHARE=false`。实体 Android／iPhone 的局域网发现、进程重启重连、手机共享、真实投送、双向传歌落盘及续听仍待真机验证。 |
| Chrome 网页遥控和大屏 | 配对及刷新后续连通过。Windows 控制台点歌在网页显示，网页暂停后 Windows 状态为暂停。大屏歌词跟随定位，切歌后更新曲目。 |
| Flutter 电脑 DSP 工作台 | 真实 Windows 会话的 44.1 kHz 测试音源在 2× 和 4× 下读回目标 88.2 kHz 和 176.4 kHz。另一会话修改 FIR 类型后工作台刷新，Windows 保持播放。测试输出报告不兼容，未报告实际升频。 |

### Windows ↔ Android 原文件传歌复验（2026-12-06）

Steam 安装版 Windows ECHO Core 使用隔离曲库，与 Android 16 模拟器 v2 配对。[传歌集成测试](integration_test/echo_link_transfer_test.dart)覆盖授权下载、PC 主动发送和手机从本机曲库上传。Windows 通过桌面共用的 Core 接口发起发送并确认保存，Android 使用正式的 MediaStore 存储适配。

| 方向 | 实测结果 |
| --- | --- |
| PC → Android | 手机主动下载和接收 PC 主动发送均成功，PC 收到主动传歌的确认。含中文名的同名 FLAC 写入 `Music/ECHO/Received` 后自动编号，两份文件的 SHA-256 与源文件一致，扫描后可从本机曲库选中。 |
| Android → PC | PC 拒绝时没有写入文件。重试并在 PC 接受后，Windows 保存的 FLAC 与源文件 SHA-256 一致，手机收到保存确认。安装版 Windows 在提前拒绝时可能关闭上传连接，手机未必能收到明确的拒绝代码。此时页面提示电脑未确认保存，并保留选曲页。 |

本轮使用 440,136 字节 FLAC，实体手机、iOS、超大文件和传输中断的真机落盘仍待验。
