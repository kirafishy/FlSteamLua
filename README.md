<div align="center">

<img src="site/app-icon.png" alt="FlSteamLua" width="80" height="80" />

# FlSteamLua

**Windows 桌面游戏库伴侣**<br />
整理游戏、Lua 配置、存档与常用桌面工具。

[![Windows](https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078D4?style=flat-square&logo=windows11&logoColor=white)](https://www.microsoft.com/windows)
[![Flutter](https://img.shields.io/badge/interface-Flutter-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev/)
[![Dart](https://img.shields.io/badge/logic-Dart-0175C2?style=flat-square&logo=dart&logoColor=white)](https://dart.dev/)
[![Pages](https://github.com/loydgik001/FlSteamLua/actions/workflows/pages.yml/badge.svg?branch=master)](https://github.com/loydgik001/FlSteamLua/actions/workflows/pages.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0-4051B5?style=flat-square)](LICENSE)
[![Version](https://img.shields.io/badge/version-0.1.24-59636e?style=flat-square)](CHANGELOG.md)

[快速预览](#quick-preview) · [快速开始](#quick-start) · [更新记录](CHANGELOG.md) · [社区](#community) · [Star History](#star-history) · [支持项目](#support-project) · [许可证](#license) · [应用介绍](https://loydgik001.github.io/FlSteamLua/)

</div>

## 项目简介

FlSteamLua 是面向 Windows 10/11 x64 的开源桌面应用。它把游戏库管理、Lua 文件、成就、云存档和常用工具放在同一套桌面界面中，方便按游戏查看和处理相关内容。

> [!NOTE]
> FlSteamLua 是独立社区项目，与 Valve / Steam 没有隶属关系。游戏购买、下载和安装由 Steam 处理；应用内功能会受游戏、账号和本机配置影响。

<a id="quick-preview"></a>
## 快速预览

<p align="center">
  <img src="site/assets/screenshots/library.png" alt="FlSteamLua 游戏库界面" width="960" />
</p>

## 主要功能

- **游戏库**：查看 Lua 库与 Steam 游戏库，搜索、收藏、导入、整理并启动游戏。
- **内容管理**：管理本地内容源与脚本；导入前可预览清单和文件变化。
- **成就与存档**：查看和管理成就、统计值、存档备份与恢复，并连接常见远端存储。
- **版本与文件工具**：查看客户端版本信息，使用文件转换、校验与常用游戏工具。
- **局域网传输**：在同一网络的设备间传输已选择的游戏相关文件，支持校验和中断后继续。
- **桌面体验**：中英文界面、明暗主题、键盘导航、托盘和任务状态展示。

<a id="quick-start"></a>
## 快速开始

下载入口：[GitHub Releases](https://github.com/loydgik001/FlSteamLua/releases) · [Gitee Releases](https://gitee.com/LoyDgIk/FlSteamLua/releases)。Windows 安装包、ZIP 便携版、源码包和 SHA-256 校验文件会随版本发布到两个发行页。

## 开发环境

- Windows 10/11 x64
- Flutter 3.50.2 stable、Dart 3.14.2
- Go 1.25
- Visual Studio 2022 Desktop development with C++ 与 Windows SDK

将 Flutter 3.50.2 SDK 解压到自选目录，在仓库根目录创建项目 SDK 链接。
以下 SDK 路径仅为示例，替换为本机实际位置：

```powershell
$flutterSdk = 'D:\SDK\flutter-3.50.2'
New-Item -ItemType Junction -Path '.flutter-sdk' -Target $flutterSdk | Out-Null
.\.flutter-sdk\bin\flutter.bat pub get
./scripts/debug-windows.ps1
```

项目脚本、VS Code 调试和该工作区的新终端均使用 `.flutter-sdk`，无需修改
全局 PATH 或替换其他项目的 Flutter。调试方式见 [Windows 调试](docs/DEBUGGING.md)。

当前 Windows 版本暂用 Skia 兼容 Flutter 3.50.2 的 ANGLE 并发问题，玻璃效果会有所降级。上游状态及恢复 Impeller 的条件见 [Windows 渲染兼容说明](docs/WINDOWS_RENDERER_COMPATIBILITY.md)。

分析、测试与 Windows 打包：

```powershell
.\.flutter-sdk\bin\dart.bat analyze --fatal-infos
.\.flutter-sdk\bin\flutter.bat test --no-pub --concurrency=1
.\.flutter-sdk\bin\flutter.bat build windows --release
./scripts/build-release.ps1
```

## 项目说明

项目文档与更新记录： [功能说明](docs/FEATURES.md) · [架构概览](docs/ARCHITECTURE.md) · [更新日志](CHANGELOG.md)。

<a id="community"></a>
## 社区

QQ 交流群：**745268752**。应用内也可从“设置 → 关于 FlSteamLua”查看反馈与支持入口。

友链：[linux.do](https://linux.do/) — 一个涵盖科技与生活领域的中文社区。

<a id="star-history"></a>
## Star History

<a href="https://www.star-history.com/?repos=loydgik001%2Fflsteamlua&type=date&legend=top-right">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=loydgik001/flsteamlua&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=loydgik001/flsteamlua&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=loydgik001/flsteamlua&type=date&legend=top-left" />
 </picture>
</a>

## 支持项目

如果 FlSteamLua 对你有帮助，欢迎加入社区交流，或通过以下方式支持项目维护 ☕

<p align="center">
  <img src="assets/support/wechat.png" alt="微信支持二维码" width="138" />&nbsp;
  <img src="assets/support/alipay.jpg" alt="支付宝支持二维码" width="138" />
</p>

<a id="license"></a>

## 许可证

本项目基于 [GPL-3.0](LICENSE) 开源。上游来源及第三方许可见 [第三方声明](THIRD-PARTY-NOTICES.md)。

## English

FlSteamLua is an open-source Windows desktop companion for organizing a Steam game library and its related files, saves, achievements and tools. It supports Windows 10/11 x64. Steam handles game purchases, downloads and installation. Features depend on the game, account and local setup.

Download links: [GitHub Releases](https://github.com/loydgik001/FlSteamLua/releases) · [Gitee Releases](https://gitee.com/LoyDgIk/FlSteamLua/releases). Windows installers, portable ZIPs, source archives and SHA-256 files are published on both release pages. Source and license notices are available in this repository.
