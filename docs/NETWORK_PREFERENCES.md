# 网络与下载来源

刮削来源和 GitHub 公开下载来源分别设置，默认使用小黑盒和 GitHub 直连。
设置保存在新应用自己的 `settings.json`：`coverCdn`、`githubMirror`。

## 名称与图片刮削

Steam 商店接口和小黑盒接口支持名称、图片；原始封面地址、Akamai 主/备用节点、
Cloudflare 和 Akamai 竖版大图仅提供图片，库名称仍从 Steam 商店接口获取。
自动模式沿用图片来源探测结果，名称按实际选中来源的能力获取。
设置中的每个选项标注能力，默认使用小黑盒。小黑盒名称根据界面语言优先读取
`name` 或 `name_en`；缺少英文名时使用其返回的名称。

库的“获取游戏名称与封面”遵循该选择，成功后保存到本地库记录。选择小黑盒时
不会因名称抓取而调用 Steam 商店接口；失败保留原记录并显示任务错误。
游戏详情仍从 Steam 获取商店介绍、价格与 DLC，但不会覆盖已刮削的库名称与图片。
这些来源来自原项目 `CdnEndpoint.cs`，列表存在不代表当前网络可达。
测速对支持名称的接口检查名称字段，并测试图片下载，展示本次延迟和错误。

主页、库、商店和详情通过 `NetworkCoverImage` 在显示时应用设置，保留原图片
作为失败回退。商店的业务对象仍保留其接口返回的图片地址；图片来源的额外
解析不会阻塞商店搜索结果。工具的封面下载也使用所选来源。

## GitHub 公开下载

`NetworkHttpClient` 在明确选择镜像后才改变下载地址。镜像候选来自原项目
`GitHubMirror.cs`：`gh-proxy.com`、`ghfast.top`、`gh-proxy.org`。
仅匿名 HTTPS GET/HEAD 的 GitHub release 文件和 raw 文件可经镜像处理。
查询参数、用户信息、Authorization、Cookie、未知自定义请求头、其他端口、
POST 和 GitHub API 均保持直连。镜像请求失败后回到原公开地址。

内核下载和清单脚本 HTTP 宿主在默认客户端上应用这项设置。注入的测试或
专用客户端不被替换。镜像不会处理 Steam 登录、应用接口或云端凭证请求。

## Gitee 更新与下载

应用更新在“设置 → 关于 FlSteamLua → 应用更新来源”选择 Gitee 或 GitHub，默认 Gitee。Gitee 固定指向 `LoyDgIk/FlSteamLua`，GitHub 固定指向 `loydgik001/FlSteamLua`；切换来源会清除旧来源的更新结果。内核仓库在内核设置中单独选择。

Gitee API、发行附件和 raw 文件不参与 GitHub 镜像重写，也不会在失败后自动切换到 GitHub。请求仍遵守操作系统的网络设置。Gitee 发行数据不包含附件大小时，应用更新依然必须通过同名 `.sha256` 附件校验后才能安装。

## 验证边界

`test/network` 包含来源解析、镜像选择、失败回退、敏感请求直连和页面测试。
这些是隔离 fixture，不是上述第三方服务的持续在线保证。
真实测速只有用户在设置中点击测试时才执行。
