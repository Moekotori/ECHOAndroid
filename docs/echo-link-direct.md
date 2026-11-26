# Echo Link 配对与地址连接

PC 实现见 [ECHOgpui](https://github.com/Moekotori/ECHOgpui)。在 PC 开启 MyGo 后，Android 可以选择附近电脑、输入地址或粘贴配对链接。GPUI 单独提供只读 Bridge 广播，Android 将它识别为曲库来源。

- 支持免配对的 PC 在 mDNS TXT 中广播 `direct=1`。在 Android 点附近电脑的「连接」或手动输入 IP 都可以发起连接，由 PC 判断是否允许免配对访问。
- 旧 PC 或需要配对时，在 PC 生成配对链接，并在两分钟内将完整链接粘贴到 Android。支持原始 `echo://pair?...` 和包含 `#pair=` 的网页遥控链接。
- Android 沿现有 `/echo-link/v2/pair` 交换 access token，再访问 v1 companion API；配对成功后沿现有流程保存凭据，后续无需重复粘贴。
- 连接附近电脑时，优先复用同协议、主机和端口的已保存凭据。已成功保存的直连 PC 可直接重连。连接失败后展开输入并显示原因。

## 局域网直连契约

- 复用 `/echo-link/v1` 状态、曲库、控制与流地址接口，JSON 形状不变。
- 无 token 的 Android 请求发送 `X-ECHO-Link-Direct: 1` 和 `X-ECHO-Link-Version: 1`，不发送 `Authorization`。
- PC 仅在 Echo Link（v1 或 Basic v2）开启、socket 来源通过局域网检查、上述请求头均匹配时接受直连。携带 Origin、Cookie、Sec-Fetch-* 或 Authorization 的请求不走免 token 分支；v2 配对和事件接口仍保留原鉴权。mDNS 的 `auth` 字段保持兼容，另加 `direct=1`。
- 旧 token 和完整配对链接继续按原路径鉴权；错误或过期凭据不会自动降级为直连。
- 直连保存地址与名称，token 为空；重启后沿现有重连流程连接。直连复用现有 v1 状态轮询，不增加新的定时器。
- PC 拒绝免配对连接时，在输入框旁提示去电脑的 Echo Link「手机」页生成配对链接。

Android 本地 HTTP 回归覆盖无凭据访问被拒绝、v2 链接换取 token、v1 状态读取及凭据重连。既有直连请求头与旧 token 测试保留。这些测试不替代真实 PC 与手机联调。

## IP、Tailscale 与 FRP

Android 的「通过 IP、域名或配对链接连接」接受以下地址。指定端口时，直接写在 IP 或域名后面。

| 场景 | 地址示例 |
| --- | --- |
| 局域网 IP | `192.168.1.20:26789` |
| Tailscale IPv4 | `100.80.10.20:26789` |
| Tailscale MagicDNS | `echo-pc.tailnet.ts.net:26789` |
| FRP TCP 映射 | `http://frp.example:36789` |
| HTTPS 代理／Tailscale Serve | `https://echo.example` |

裸 IP／域名默认端口为 26789；完整 HTTP(S) 地址省略端口时分别为 80／443。端口以 PC 实际监听值或隧道外部端口为准，Tailscale 两端需已加入可互通的组网。跨网不依赖附近设备发现。

首次跨网连接：在 PC 的「ECHO Link → 网络 → 内网穿透与组网」保存手机可访问的完整 HTTP(S) 地址，然后重新生成并粘贴配对链接。FRP 将外部端口映射到 PC 实际监听端口；HTTP(S) 代理转发整个根路径，保留 Authorization、Range 和请求体，关闭 SSE 缓冲。PC 当前监听 IPv4；不支持子路径代理。Android 沿用系统 DNS 和证书验证。

配对后可输入相同 IP／域名或选择已保存电脑重连，复用该 origin 的 token 和 v2 实时事件能力。更换协议、主机、端口或 token 不会继承其他地址的凭据和能力。PC 配置外部地址后禁用免配对直连，不能只填写公网 IP 跳过首次配对。

这里只适配 Android 客户端，不安装或配置 Tailscale、frpc/frps。手机反向共享需要单独可达的手机地址／隧道，见 [手机曲库共享](echo-link-phone-library.md)。

### 配对与实时状态兼容

- 配对换取 access token 后，遥控会话立即绑定正式凭据，播放/暂停、进度和音量操作不会继续使用配对 secret。
- 同步会话绑定本次连接的代数；断开后重连，即使地址和 token 相同，旧预览与在途读取结果也不能继续用于同步写入。
- PC v2 的 `queue` 可能只有 `revision`、`currentQueueId`、`currentTrackId`、`total` 摘要。摘要更新队列身份，只有明确的 `items` / `tracks` 数组替换队列条目。
- v1 的 `updatedAtEpochMs` 与 v2 的 `observedAt` 都使用 PC 时钟判定新旧，不混用手机接收时间。
- 已配对 v2 客户端使用 `/echo-link/v2/queue?page=…`（当前每页 24 行）；直连或 legacy token 使用 `/echo-link/v1/queue?page=…`（当前每页 50 行）。读取响应中的 `pageSize`、`total` / `totalCount`，按实际页宽翻页；缓存最多 1000 行并保持整页边界。
- 仅在上述队列路径返回 404 时兼容 `/echo-link/v1/playback/queue?page=…&pageSize=100`；鉴权失败不回退。新版 GPUI 通过 `companionPlaybackControls` 声明点播、移除、拖动、播放顺序和倍速能力，直连和配对都可使用。队列操作使用能区分重复歌曲的条目标识。拖动同时校验队列版本，成功后重新读取当前页。
- v2 队列摘要更新总数并保留已加载条目；v1 状态轮询保留 v2 事件提供的播放顺序。v2 嵌套错误对象提取 `message` / `code`，SSE 握手失败保留 HTTP 状态以处理凭据撤销。

GPUI 配对遥控通过 v2 修改播放顺序、设置 0.5×–2× 倍速，以及带播放实例 ID 的进度跳转。当前歌曲已更换时，PC 会拒绝过期跳转。Android 使用 PC 返回的倍速外推进度，读取 GPUI 的结构化歌词（逐字、翻译与偏移），并兼容 v1 歌词响应。GPUI 歌单版本发生变化时，已加载的曲库会在前台刷新。

## 固定音量反馈

PC 开启固定音量时，v1 状态和 v2 状态／事件快照在 playback 中返回可选字段 `volumeControlEnabled: false` 与 `volumeLockedReason: "fixed_volume"`。Android 禁用音量滑块并显示锁定原因；播放、暂停和跳转仍可用。关闭固定音量后，字段恢复为 `true` 与 `null`，沿现有状态更新恢复音量控制，不新增轮询。

PC 对受限的音量指令返回 HTTP 409 `fixed_volume`。Android 保留连接并提示原因。旧 PC 缺少这些可选字段时保持原有音量控制行为。

## Android 会话与响应处理

- 配对、曲库、队列、流地址与歌词的完整响应解析在计算调度器执行，网络仍使用可取消的异步请求。
- v2 事件流单独使用 45 秒读取超时，容纳 PC 的 15 秒心跳；普通控制请求保留原超时，两者复用连接池与线程池。
- 完整事件快照以单个最新待处理项交给会话协程，避免后台网络回调直接修改会话状态；更旧的 HTTP 状态不会覆盖刚收到的事件快照。
- 临时事件失败按 1、2、4 秒最多重试三次；永久失败或预算耗尽时使用现有轮询。收到首个快照后才降到低频心跳轮询，稳定 30 秒后可重置下一轮失败预算，避免短连接反复重试。
- 退到后台、断开连接与凭据失效时取消订阅；回到前台立即刷新一次状态。切换 PC 或更换同一 PC 的凭据时，旧事件与请求结果不得恢复旧状态。
## 收藏与普通歌单同步（元数据协议 v1）

GPUI 沿用 Android 的同步契约。依靠配对 Bearer 凭据，收藏和普通歌单支持追加及带版本的完整同步。GPUI 只写入自己的本地库，保留旧桌面和手机的同步键。含有本地无法表示的成员时，GPUI 保留已有成员。本来的同步入口可继续连接支持相同协议的旧 PC。

- `GET /echo-link/v1/library/sync/collections`：返回 `version: 1` 和最多 501 个收藏/普通歌单摘要。
- `GET /echo-link/v1/library/sync/tracks?key=…&offset=…`：每批最多 200 条，offset 为 200 的倍数。
- `POST /echo-link/v1/library/sync/merge`：请求包含 `version: 1`、`preview`、`collection` 和 `tracks`；`preview: true` 仅检查匹配，不修改曲库。返回 `matched`、`skipped`。

collection 包含 key、name、trackCount、favorites。收藏 key 为 `favorites`，普通歌单 key 使用 `pc:` 或 `android:local:` 前缀。接收端保存原 key，往返同步和重试复用同一份歌单。

歌曲引用只有 title、artist、album、durationMs，不包含 URI、本机路径、凭据、歌词、封面或音频。依歌名、艺术家、可用的专辑与时长（容差 2 秒）匹配已有本地歌曲；多个匹配、未找到或无法确定唯一性时跳过，不从 PC 下载音频。每次预览最多 10,000 条引用，按批次取消。

合并只追加目标设备缺少的歌曲，保留目标已有名称和顺序，不传播删除。智能歌单规则不跨设备同步。取消或断线保留已完成的批次；再次预览后重试不会重复添加歌曲。此版本不在后台自动同步，也不包含删除冲突裁决。
## 完整同步扩展（状态协议 v2）

此扩展保留 v1 的追加合并接口。`GET /echo-link/v1/library/sync2/state?key=…` 返回 key、name、exists、tracks 和 revision；`POST /echo-link/v1/library/sync2/replace` 接收 version=2、expectedRevision、desired。所有调用沿用已配对 Bearer token。

手机保存两台设备各自上次完成同步的状态，比较新增、移除、名称和顺序变更。单侧修改应用到对方；双方均修改时，用户必须选择手机版本、电脑版本或合并曲目。合并模式保留各自名称及现有顺序；删除会明确显示在预览中，且仅删除歌单和收藏引用，不删除音频。

应用时再次检查 revision；内容在预览后变化会返回 409，要求重新预览。歌曲无法唯一匹配时保留目标已有曲目，不执行相关移除和重排，返回 missing / keptExisting。两台设备之间不可能建立一个数据库事务；中断可能保留已完成的步骤，下一次需重新预览。

每次预览最多包含两端合计 10,000 条引用，状态基线有数量与字节上限，取消时终止未发出的后续操作。旧 PC 未提供状态接口时，可切回兼容的追加合并。


## 个人听歌状态扩展（可选能力 v1）

从连接页的同步面板进入「个人听歌状态」，先查看手机和电脑的数据量，再选择同步方向。仅使用配对凭据，不接受局域网免凭据直连或浏览器来源；旧电脑返回 404/501 时显示不支持，不影响原联动。

- `GET /echo-link/v1/personal-state`：返回 `version: 1`、`revision`、`history`、`bookmarks`、`lyricsOffsets` 与可空的 `resume`。歌曲只携带标题、艺人、专辑、毫秒时长，不携带 URI、路径、音频、凭据或歌词正文。
- `POST /echo-link/v1/personal-state`：接收 `version: 1`、`expectedRevision` 和预览后的 `state`，返回 `historyAdded`、`bookmarksApplied`、`offsetsApplied`、`missing`、`unsupportedBookmarks`。revision 变化时拒绝覆盖并要求重做预览；resume 不参与 revision，也不会由 POST 自动启动播放。
- 每份快照最多 1,000 条收听、500 个收藏、500 项歌词偏移，传输上限 1 MiB；超出时按稳定顺序裁减，预览数量以实际传输内容为准。歌词偏移限定 ±30 秒，歌曲匹配保留版本信息并拒绝不确定的匹配。
- 历史按实际时间与歌曲身份合并，重复导入不新增相同记录。双方不会传播历史删除。Android 保留历史的本地日期/小时；PC 历史事实为绝对时间，日期和时段按 PC 时区解释。
- PC 的片段包含 `positionMs` 与可选的 `endPositionMs`；Android 会保留导入片段的结束位置以便回传。PC 返回 `pointBookmarks: false` 时不支持手机单点书签，跳过并报告 `unsupportedBookmarks`，不伪造短片段。备注长度超过目标能力时同样跳过，来源记录保留。
- 备注和歌词偏移按用户选择的来源应用。PC 只更新已有歌词缓存的偏移；没有可用歌词或曲目无法唯一匹配时报告未匹配。跨存储步骤不是一个事务，中断时部分操作可能完成，重试前需重新预览。
- 「在手机上接着听」是独立主动操作：重新读取电脑的真实曲目与位置，确认仍是预览的歌曲后，用手机可用的对应版本替换手机队列。不自动播放陌生内容，也不传输音频文件。

## 手机播放状态

配对连接可用 `PUT /echo-link/v2/phone-presence` 上报曲名与艺人，发送 `{"track":null}` 清除状态。Android 仅在用户启用开关后上报。GPUI 保留最近一条有效状态，90 秒未更新就清除。Steam 桌面端沿用本机隐私设置，桌面正在播放或一起听歌时优先显示本机状态。

Subsonic / Navidrome 写回在曲库歌单页的「管理服务器歌单」操作，支持新建、改名、删除和成员增删；收藏也写回服务器。只有服务端确认成功后更新本地索引，失败保留原状态。其他远程来源保持只读。
