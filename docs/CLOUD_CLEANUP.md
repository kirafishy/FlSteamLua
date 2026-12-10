# SteamTools 存档污染修复

[English](CLOUD_CLEANUP.en.md)

云存档维护菜单提供本地污染修复，用于多个 Lua 游戏共用 AppID 760 云存档后，其他游戏文件混入本地 `remote` 的情况。扫描结果按游戏和账号显示文件、候选数量与大小，支持搜索和逐项选择。

## 扫描与分类

扫描当前 Steam 和内核 `config/stplug-in` 中具有自身 `addappid` 声明的游戏，对应账号 `userdata/<account>/<AppID>/remote`。AppID 7 与 760 不参与扫描。

| 类型 | 处理 |
| --- | --- |
| 幽灵条目 | remotecache 的 SHA 全零、大小零、`syncstate=2`；即使文件缺失也可修正条目。 |
| 其他游戏文件候选 | 不受有效 remotecache 追踪，且具有明确其他 AppID 目录或编码前缀。 |
| 跨游戏同名文件 | 仅列为检查项；同名 `save.dat` 不足以判定污染。 |
| 有效追踪或无法归属 | 保留检查，不作为可直接删除的候选。 |
| 无法解析的 remotecache | 记录跳过路径，该账号/游戏不生成清理项，其他结果继续扫描。 |

搜索只筛选展示；一键清理仍针对完整扫描候选，执行前列出全部目标。插件存储、插件缓存与外部 AutoCloud 存档不在范围内；远端 760 管理使用独立页面。

## 清理与恢复

写入与恢复要求关闭 Steam。清理前备份并校验 SHA-256，再核对目标内容；同大小修改也会停止操作。只删除选择文件及对应 remotecache 条目，保留其他条目和 change number。

备份位于 `backups/cloud-cleanup/cleanup-*`，manifest 记录原路径、大小、摘要和时间，保留原始文件及 VDF 字节。取消或部分失败从已验证备份恢复本次修改。

“恢复备份”先展示目标并校验全部备份，另存目标当前文件后恢复选定版本；原备份仍可继续使用。业务规则来源与 MIT 声明见[上游记录](UPSTREAMS.md)。
