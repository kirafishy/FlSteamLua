# Steam 客户端历史目录

[English](README.en.md)

`catalog.json` 提供离线 Build/快照候选元数据。原始数据参考 SteamVault 目录，不包含其程序代码、翻译记录或可执行文件；来源说明见[上游记录](../../docs/UPSTREAMS.md)。

应用从 Valve 官方清单和配置的 Wayback 索引发现版本，选择候选后再解析并校验真实架构、Build 和包摘要。离线目录不保证历史包持续可下载，不匹配的 manifest 不用于安装。

缓存和安装流程见[架构概览](../../docs/ARCHITECTURE.md)。
