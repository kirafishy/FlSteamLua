# 公开网站内容源

[English](public_content_sources.en.md)

以下内置来源接受 AppID，无需 API key。在“内容源”中配置、测试和启停，点击来源打开其配置，JavaScript 编辑是独立操作。

| 来源 | 能力 | 下载行为 |
| --- | --- | --- |
| [ManifestHub / Trionine](https://manifesthub.trionine.com/) | Lua、清单文件 | 读取网站 Lua 索引和文件仓库；按所选 Depot/版本下载，不用另一版本替代缺失文件。 |
| [SteamToolsApp](https://steamtoolsapp.com/) | Lua | 先确认游戏索引，拒绝缺失游戏的通用模板；网站访问验证可能阻止应用请求。 |
| [ManiLuaHub](https://maniluahub.com/zh/docs) | Lua | metadata API 必须报告已验证条目，拒绝未验证占位响应。 |

它们与需 API key 的 ManifestHub2 分开。`key.vdf` 是 depot 密钥文件，不是二进制 manifest，因此 Lua-only 来源不能充当清单文件来源。

双能力来源可只导入 Lua；明确请求清单时，缺失清单会报错，不改用其他版本。Lua 原文须声明请求的 AppID，错误页面、访问验证和不匹配 AppID 会被拒绝。

网站可用性和覆盖范围独立变化。浏览器的验证状态不自动共享给应用，可选择其他来源或手动下载。更新内置脚本不会覆盖用户已编辑保存的同名自定义脚本。开发接口见[JavaScript 内容源](editor_content_source_zh.md)。
