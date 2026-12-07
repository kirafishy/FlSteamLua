# Windows 调试

项目使用 Flutter 3.50.2 stable（Dart 3.14.2）。先按
[开发环境](../README.md#开发环境) 创建仓库根目录的 `.flutter-sdk` 链接，再运行：

```powershell
./scripts/debug-windows.ps1
```

脚本使用 `.flutter-sdk/bin/flutter.bat` 和 `lib/main.dart` 启动 Windows Debug 应用，并输出 Dart Tooling
Daemon（DTD）地址。保留运行终端即可继续热重载；`r` 热重载，`R` 热重启，
`q` 退出。该入口沿用应用的现有设置和数据。临时构建文件写入项目的
`.temp/windows-debug`。脚本仅在运行期间将项目 SDK 的 `bin` 放在 PATH 首位，
退出时恢复当前终端原有的 TEMP、TMP 和 PATH，不修改系统环境或其他项目的 SDK。

VS Code 安装 Dart/Flutter 扩展后，也可以选择 `FlSteamLua Windows Debug`
启动配置并按 F5。启动任务会创建相同的 `.temp/windows-debug` 目录，
并将调试进程的 TEMP/TMP 指向这里。工作区设置通过 `.flutter-sdk` 固定 Dart/Flutter
扩展使用的 SDK；新开的集成终端也使用项目 SDK，重新打开终端即可应用该设置。

正式构建脚本和视觉验证运行器也使用 `.flutter-sdk`。构建临时文件分别位于
`.temp/release` 和 `.temp/visual-validation/`；PowerShell 脚本退出后恢复调用者环境，
Python 运行器只向其子进程传入 SDK PATH 和临时目录。

应用采用单实例运行。若已经打开 Release 版，先正常退出该实例，再启动
Debug 版；Release 实例不提供 Dart VM 调试服务。

## Codex 连接

使用同一个 Dart MCP 服务依次执行：

1. `dtd` 的 `listDtdUris`，找到本仓库的调试会话。
2. `dtd` 的 `connect`，传入该会话 URI。若自动发现尚未显示，使用运行终端中
   `The Dart Tooling Daemon is available at:` 后的 URI。
3. `dtd` 的 `listConnectedApps`，确认返回本项目正在运行的 Flutter 应用。
4. 再调用 `hot_reload` 或 `hot_restart`。

DTD 连接与应用启动是两个步骤；列出 URI 不代表已经连接应用。退出调试进程后，
原 URI 失效，下一次启动需重新发现并连接。

界面改动的 Release 截图与隔离场景验证见 [Windows 界面视觉验证](VISUAL_VALIDATION.md)。
