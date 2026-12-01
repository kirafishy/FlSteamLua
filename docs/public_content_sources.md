# Public website content sources

The built-in sources below accept an AppID and do not require an API key. Open
**Content sources** to configure, test, enable or disable each source. A normal
click opens its configuration; editing the JavaScript remains a separate action.

| Source | Capabilities | Download behavior |
| --- | --- | --- |
| [ManifestHub (Trionine)](https://manifesthub.trionine.com/) | Lua and manifest files | Uses the website's Lua index and referenced file repositories. Manifest downloads honor the selected depot/version; without an explicit version they query public Steam depot versions. Unavailable files are not substituted with another version. |
| [SteamToolsApp](https://steamtoolsapp.com/) | Lua | Confirms the game is indexed before fetching its Lua. Generic templates for missing games are rejected. The site may block application requests with an access check; a successful browser visit does not authorize the app's HTTP connection. |
| [ManiLuaHub](https://maniluahub.com/zh/docs) | Lua | Requires the metadata API to report a verified entry before fetching Lua. Unverified placeholder responses are rejected. |

These names are separate from the existing ManifestHub2 source, which uses an
API key. A `key.vdf` is a depot-key file, not a binary Steam manifest; the two
Lua-only sources therefore do not appear as manifest-file providers.

Sources with both capabilities can also import Lua alone. The manifest source
defaults to unspecified; select the same source explicitly when manifest files
are needed. An explicit manifest request fails with a clear message if those
files are unavailable, without substituting a different version.

Lua downloads keep their original text and must declare the requested AppID.
Website error pages, access challenges and mismatched AppIDs are reported as
errors. Site availability and coverage can change independently of the app.

用户说明：三个来源都会出现在“内容源”列表，按各自能力选择即可。Trionine
支持 Lua 和清单文件；SteamToolsApp、ManiLuaHub 提供 Lua。SteamToolsApp
如返回访问验证，需要改用其他来源或到网站手动下载，浏览器验证状态不会自动
同步到应用。更新内置脚本不会覆盖用户已经编辑保存的同名自定义脚本。

双能力来源也可以只导入 Lua。清单来源默认不指定，需要清单文件时可显式选择
同一个来源；明确请求的清单缺失时会提示失败，不会自动改用其他版本。
