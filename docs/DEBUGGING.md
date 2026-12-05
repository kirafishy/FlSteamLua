# Windows 调试

在仓库目录运行：

```powershell
./scripts/debug-windows.ps1
```

脚本使用 `lib/main.dart` 启动 Windows Debug 应用，并输出 Dart Tooling
Daemon（DTD）地址。保留运行终端即可继续热重载；`r` 热重载，`R` 热重启，
`q` 退出。该入口沿用应用的现有设置和数据。临时构建文件写入项目的
`.temp/windows-debug`，退出脚本后恢复当前终端的 TEMP/TMP。

VS Code 安装 Dart/Flutter 扩展后，也可以选择 `FlSteamLua Windows Debug`
启动配置并按 F5。启动任务会创建相同的 `.temp/windows-debug` 目录，
并将调试进程的 TEMP/TMP 指向这里。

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
