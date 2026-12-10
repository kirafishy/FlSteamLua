# 局域网游戏传输

[English](LAN_TRANSFER.en.md)

局域网传输由独立 Go `lan_transfer_engine.exe` 处理发现、TLS、manifest、块传输、暂存和安装。Flutter 负责设备确认、目标库和任务界面，游戏内容不经过 Dart 数据通道。

## 使用流程

1. 两端运行协议版本一致的 FlSteamLua，在接收端开启“允许向此设备传输”。
2. 发送端选择游戏、设备和需要的附加文件；可一次选择多台设备。
3. 接收端确认设备与目标 Steam 库，引擎校验已有内容并请求缺失块。
4. 接收内容校验完成后进入安装；Steam 运行时等待用户退出，包括托盘实例。
5. 安装写入游戏文件、ACF、Lua 和 depot manifest，保留 Lua 启停状态与计划外文件。

附加文件默认不选择，可包括 Mod、配置或游戏目录内存档；按文件预览后再选择。离开详情页不停止传输，任务中心可重新打开。

## 发现与身份

UDP 发现使用 `239.255.42.99:47821`，支持广播和手动 IP；TCP 传输使用 `47821`。协议标识为 `flsteamlua-lan/8`，双方须使用同一版本。

设备生成 ECDSA P-256 证书，使用 TLS 1.3 双向证书认证及 SHA-256 指纹。未知设备需确认；可记住设备、目标库和自动接受选择。文件与块复用已建立的 TLS 连接。

## 引擎与 IPC

引擎按数据目录单实例，在传输入口按需启动；允许接收时随应用启动，应用退出时关闭。Dart 通过继承 stdin/stdout 使用逐行 JSON-RPC，响应携带 `id`，异步通知使用 `event/data`，日志走 stderr。

响应和 `session.updated` 带递增 `revision`，页面只接受同会话较新快照。计划以 `planId` 保留在引擎，Dart 只接收分类、大小、数量和附件摘要。

主要命令包括 `hello`、`configure`、`discovery.start/stop`、`peer.probe`、`plan.prepare/discard`、`send.start`、`send.batch.start`、`offer.accept/reject`、`session.pause/resume/cancel/list`、`batch.pause/resume/cancel`、`history.clear`、`trust.set`、`cache.stats/clear` 和 `shutdown`。

## 内容计划与校验

计划先读取 ACF 的 `InstalledDepots`，再用 `MountedDepots`；无 depot 安装信息时才参考 Lua 固定清单。读取 manifest 与文件元数据时不预先哈希整个游戏。实际清单内缺失文件报错，清单外文件作为可选附件。

尺寸差异文件和已选附件在发送时计算实际摘要与 4 MiB 块。同尺寸官方文件先沿用 manifest 摘要；接收发现不符时请求按文件重算，发送端排空在途确认、修订计划并重传。原始 depot manifest 不被补丁摘要替换。

接收先实读校验本地候选，再返回缺失位图；路径与大小相同不表示内容相同。暂停和重启后重新检查暂存数据。块可以在同位置原位复用，移位或跨文件复用则写入同卷 staging。

每个网络帧有 24 字节头，含 `FLST`、版本、类型、flags、stream ID、长度和 CRC32C。控制消息采用 Protobuf，块消息采用二进制数据。块校验 SHA-1，manifest 附件校验 SHA-256。初次 offer 只传游戏和数量摘要，接受后才传完整计划及位图。

网络/持久化边界检查路径、保留名、ADS、块引用范围与摘要，目标库下 junction/symlink 不参与写入或清理。编码与原始长度在解压前验证，解压后长度和摘要必须匹配。

## 多设备与传输额度

`bundleId` 标识内容，`batchId` 标识固定设备集合，`sessionId` 标识单设备。批次共享计划，连接、位图、暂停和错误各自独立；某设备等待、拒绝或失败不阻止其他设备。

最多 4 台已接受并扫描完成的设备同时发送，更多设备排队。每设备最多 32 块、16 MiB 原始字节在途，发送设备合计最多 64 MiB；单块最大为 16 MiB 减 13 字节。额度在准备前取得，ACK 或连接结束后归还。

共享源块缓存最多 64 MiB，活跃引用不能被淘汰，相同读取/编码请求合并。这个值限制发送缓存，不是整个进程内存上限。接收端使用有界队列及复用帧缓冲，避免随游戏大小无限增长。

压缩默认关闭。启用时可对至少 4 KiB 的块尝试 LZ4，仅节省至少 5% 时发送压缩编码；根据实际网络与内容比较总耗时。网络速度按编码后块字节计算，逻辑进度包含本地复用；磁盘进度按实际暂存写入计算。

## 暂停、安装与历史

收齐、校验并写入暂存后，接收端确认数据完成，发送端释放连接。后续等待 Steam、验证与安装由接收任务独立完成。新游戏移动已验证目录，已有游戏更新计划文件并保留 Mod、存档等其他内容；最后写 ACF、Lua 和 manifest。

暂停/断线保留 `steamapps/.flsteamlua/incoming/<bundleId>/state.bits` 与暂存。重启后未完成任务恢复为暂停，由发送端继续，接收再次校验并只请求缺失块。文件提交阶段不支持中途取消。

批次继续只恢复暂停设备，失败/拒绝可单独重试；取消保留已结束结果。清除历史只移除已结束的任务元数据，保留游戏、暂存和信任设备；活动/暂停任务不清除，批次需全部结束。清理暂存须先结束相应任务，清理后失去续传数据。

原生模块接口与构建入口见 [LAN engine](../native/lan_transfer_engine/README.md)，许可证见[上游记录](UPSTREAMS.md)。
