# OpenSteamTool 内核管理

FlSteamLua 负责准备内核文件、注入入口和 Steam 侧配置；OpenSteamTool 在 Steam 进程内加载 Lua、处理清单和票据，并按配置承载 CloudRedirect。客户端显示的文件写入结果和内核运行结果属于不同状态。

## 内核来源

仓库模式默认使用 FlSteamLua 自维护的 [Gitee 仓库](https://gitee.com/LoyDgIk/OpenSteamTool)。仓库设置页也可快捷填入：

- `huanyuejue/OpenSteamTool`：持续维护的社区分支。
- `OpenSteam001/OpenSteamTool`：原官方仓库，已停止维护。

用户可以填写完整的 GitHub 或 Gitee 仓库地址；简写 `owner/repository` 表示 GitHub。Gitee 的发行查询、附件下载和自定义 TOML 仓库 raw 请求使用原地址，不经过 GitHub 镜像。

发行列表会排除自动生成的源码包和名称带 `Source` 的压缩包。下载后的发行包和本地导入 ZIP 统一进入本机内核缓存，远程包以仓库地址和版本共同标识；在两个平台间切换同名版本不会复用另一来源的缓存。

## 包管理

- 从当前仓库刷新发行版本，或导入本地内核 ZIP。
- 检查包内已知 DLL、解压路径和大小限制。
- 下载、缓存、删除和切换历史内核包。
- 在修改 Steam 文件前确认 Steam 已退出。
- 切换或卸载前创建恢复快照，并可从备份侧栏恢复。

## 运行入口

内核使用一个活动注入入口，可在 `dwmapi.dll` 与 `version.dll` 之间切换。启用、禁用或修改入口都先写入恢复快照。

## 专用目录安装

安装方式可在 Steam 目录和 FlSteamLua 专用目录之间切换。专用目录固定为
`%LOCALAPPDATA%\FlSteamLua\ost`，客户端负责迁移内核、Steam 数据模式文件与
CloudRedirect 数据。

公开 OpenSteamTool 构建仍从 `steam.exe` 所在目录读取 `opensteamtool.toml`、
`config/lua` 和 `opensteamtool` 数据，因此专用模式由 FlSteamLua 的启动器挂起
启动 Steam，再把专用目录中的运行配置临时桥接到 Steam 根目录。Steam 退出后，
启动器恢复原文件并移除本次生成的分流副本。通过该模式使用时必须经 FlSteamLua
或它创建的启动快捷方式启动 Steam。

## 兼容与修复

客户端可读取 Steam DLL 指纹，选择清单请求码来源，并获取对应的 TOML 兼容文件。内核残留扫描会区分 OpenSteamTool、SteamTools、TB/BIAO 和 Steam 配置数据；清理前展示路径、类型、大小和可清理状态。

## 安全边界

- Steam 运行时拒绝修改内核文件和注入入口。
- ZIP 包只接受允许的文件，并拒绝路径穿越和模糊的重复 DLL。
- 所有切换、启停、入口调整和卸载操作均保留恢复快照。
- 残留清理使用最新扫描结果并重新校验 Steam 目录边界。

来源角色和许可信息见 `UPSTREAMS.md`。
