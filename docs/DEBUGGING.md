# Windows 开发与调试

[English](DEBUGGING.en.md)

本文说明 FlSteamLua 的 Windows 开发环境、调试入口和常用检查命令。所有命令在仓库根目录执行。

## 开发环境

项目使用完整官方 Flutter SDK，固定版本与 [Windows 发布工作流](../.github/workflows/release.yml)一致：

| 项目 | 版本或要求 |
| --- | --- |
| Flutter | `3.51.0-1.0.pre-702` |
| Framework commit | `340a150332b6239c4f92e815913ec5248fc5aa49` |
| Dart | `3.15.0-235.0.dev` |
| 操作系统 | Windows 10/11 x64 |
| 原生工具链 | Visual Studio 2022 Desktop development with C++、Windows SDK、CMake |
| 局域网引擎 | Go 1.25 |

从官方仓库克隆 SDK，检出固定 commit，并建立 `.flutter-sdk` 链接。示例 SDK 路径可替换为本机位置：

```powershell
$flutterSdk = 'D:\SDK\flutter'
git clone -c core.longpaths=true https://github.com/flutter/flutter.git $flutterSdk
git -C $flutterSdk checkout --detach 340a150332b6239c4f92e815913ec5248fc5aa49
New-Item -ItemType Junction -Path '.flutter-sdk' -Target $flutterSdk | Out-Null
.\.flutter-sdk\bin\flutter.bat pub get
```

项目脚本与 VS Code 配置使用这个链接，不需要更改全局 Flutter、PATH 或其他项目的 SDK。Windows runner 使用该 SDK 的默认渲染后端。

## 启动与热重载

```powershell
./scripts/debug-windows.ps1
```

脚本启动 `lib/main.dart` 的 Windows Debug 应用，输出 Dart Tooling Daemon（DTD）地址。保留终端后，按 `r` 热重载、`R` 热重启、`q` 退出。应用采用单实例运行；启动 Debug 前应正常退出已打开的 Release 实例。

在 VS Code 中安装 Dart/Flutter 扩展后，也可选择 `FlSteamLua Windows Debug` 并按 F5。工作区配置和新开的集成终端使用 `.flutter-sdk`。其他 Dart 调试客户端可使用终端打印的 DTD URI；调试进程退出后原 URI 失效。

调试入口使用现有应用配置和数据。脚本临时设置进程的 TEMP、TMP 和 PATH，退出后恢复原值；调试临时文件位于 `.temp/windows-debug`。

## 分析、测试与构建

应用静态分析：

```powershell
.\.flutter-sdk\bin\dart.bat analyze --fatal-infos
```

本地 UI 包在各自目录分析。测试按受影响的核心逻辑和行为选择，文案或简单样式调整通常不需要专门测试。`scripts/test-flutter.ps1` 可读取 UTF-8 测试清单，每行是仓库相对路径，支持应用、Prism 和 Flapp 三个测试目录：

```powershell
./scripts/test-flutter.ps1 -ManifestPath .temp/selected-tests.txt
```

先创建清单并列入需要运行的已有测试。`-FullTests` 用于明确需要完整回归的情况。UI 包测试在对应包内运行，避免把应用分析结果当作依赖包的分析结果。

Windows 安装包、便携包和源码包统一由以下入口构建：

```powershell
./scripts/build-release.ps1
```

发布所需的 Inno Setup、版本约定和产物说明见[发布指南](RELEASING.md)。实际渲染、动画或原生交互需要确认时，可使用[按需视觉验证](VISUAL_VALIDATION.md)。调试、Release 和视觉场景构建共用 Windows 输出目录，应串行运行。
