# 数据位置与迁移

[English](DATA_MANAGEMENT.en.md)

“设置 → 数据管理”展示应用数据目录的大小、文件数和管理入口。本文说明统一存储根目录及各类文件的归属。

## 应用目录

默认目录是 `%LOCALAPPDATA%/FlSteamLua`。`settings.json` 始终保留在该默认目录，其中 `storageBasePath` 指定应用数据的统一根目录；未指定时使用默认目录。`AppPaths` 将各分类和应用自有工具路径解析到这个根目录。

| 分类 | 内容 |
| --- | --- |
| `cache` | 封面、订阅元数据等可重新获取的缓存。 |
| `backups` | Lua、存档、内核及其他可恢复操作备份。 |
| `downloads` | 修改器、补丁、更新与生成结果等下载文件。 |
| `logs` | 应用运行与诊断日志。 |
| `data` | 内容源配置、业务状态、LAN 引擎状态和工具安装记录。 |

Lua 加载路径、Steam 安装、游戏目录和外部 CloudRedirect 配置由各自功能管理，不随应用根目录直接重定向。对应分类按钮可打开实际目录。

## 更改位置与清理

更改根目录会启动迁移任务。服务先排空相关工作并独占复制阶段，文件复制成功后才提交新路径；取消或失败保留原数据。服务随后使用新路径恢复，复制期间新下载和任务不能继续写入旧目录。

清理缓存移除应用缓存目录、密钥内存缓存、Flutter 图片缓存及 LAN 块缓存，不删除备份、下载、设置和游戏存档。其他分类清理通过各功能自己的预览与确认入口执行。

## 补丁与工具存储

| 位置 | 内容 |
| --- | --- |
| `data/patch-downloads.json` | 下载来源、资源/内容版本、游戏绑定、摘要、大小、说明和包密码。密码属于普通库存 JSON。 |
| `downloads/patches/archives` | 按内容摘要保存的不可变包；最后一个库存引用移除后可删除对应文件。 |
| `<game>/.flsteamlua-patches.json` | 游戏内分层安装记录、Build、文件摘要与备份引用。 |
| `<game>/<file>.bak` | 首次原件；成功最终恢复后消费，后续安装不覆盖。 |
| `backups/patches/<game-directory-id>` | 部署快照、事务恢复日志及已有安装记录引用的原件快照。 |
| `data/offline-patch/tools` | 独立安装的 Goldberg 与 Steamless 包。 |
| `data/offline-patch/deployment.json` | 离线部署默认值，与工具版本分开。 |
| `data/offline-patch/steamless.json` | 手动 Steamless 操作选项。 |
| `<game>/.flsteamlua-offline-patch.json` | 离线部署位置、受管文件与原存在状态。 |

本地导入先复制进受管下载目录，不继续依赖原文件位置。源绝对路径只参与归一化资源 ID 的哈希，不直接保存在库存中。下载与受管备份使用相对引用，迁移应用根目录后仍可解析；游戏相邻 `.bak` 留在游戏目录。

删除下载包不删除已安装部署快照或原件。离线工具换版本只替换工具目录，不等于修改或恢复游戏。操作细节见[游戏补丁](GAME_PATCHES.md)，其他备份入口见[操作备份与恢复](BACKUP_RECOVERY.md)。
