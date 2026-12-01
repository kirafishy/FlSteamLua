# Lua 配置开发说明

本说明针对 FlSteamLua 使用的 OpenSteamTool 维护分支。Lua 编辑器修改配置文件；结构分析只读取可静态识别的内容，不执行脚本。

## 先区分这些标识

| 名称 | 含义 | 配置位置 |
| --- | --- | --- |
| AppID | 游戏或 DLC 等应用的标识 | `addappid`、`addtoken` |
| DepotID | 存放游戏文件的仓库标识 | 带密钥的 `addappid`、`setManifestid` |
| Manifest GID | 某个仓库的一版文件清单 | `setManifestid` 的第二参数 |
| Build ID | 应用的构建版本标识 | 不能当作 Manifest GID |
| Depot key | 仓库文件解密密钥 | `addappid` 的第三参数 |
| App access token | 按 AppID 使用的元数据访问令牌 | `addtoken` |
| AppTicket / ETicket | 应用票据数据 | `setAppTicket` / `setETicket` |

AppID 与 DepotID 不能互相代替。DLC 可能直接使用本体已下载的文件，也可能有独立仓库。应依据 SteamCMD 的仓库关联及实际清单判断；只有 `dlcappid` 的空仓库占位不能证明存在需要下载的独立文件。密钥按 DepotID 匹配，access token 按 AppID 匹配。

## 最小配置

```lua
-- 以下数字仅用于演示结构，请替换为目标游戏与 DLC 的真实 AppID。
addappid(100000)
addappid(100001)

-- 独立仓库需要密钥时，再写入真实 DepotID 和该仓库的密钥。
-- addappid(100010, 1, "<该 DepotID 的 64 位十六进制密钥>")

-- 需要元数据访问令牌时，按 AppID 配置。
-- addtoken(100000, "<十进制 uint64 访问令牌>")

-- 固定仓库文件清单版本时，GID 保持为字符串。
-- setManifestid(100010, "<十进制 uint64 Manifest GID>")
```

带尖括号的行是注释示意，不能原样启用。不同仓库有各自的密钥；不能把 DLC 的 AppID 当作其 DepotID 来猜测密钥。

## 内核函数

### `addappid(id [, flag [, key]])`

第一参数为 32 位无符号整数范围内的整数标识；实际配置应使用有效的正数 ID。只传 ID 时添加应用或仓库记录；第三参数提供仓库密钥。当前内核只接收恰好 64 个字符的 key，配置时应提供真实的 64 位十六进制仓库密钥。

当前维护分支**不读取第二参数**。`0` 或 `1` 不决定第一参数是 AppID 还是 DepotID，也不决定密钥是否生效。FlSteamLua 生成带密钥记录时通常写 `1`；识别应用与仓库要看 SteamCMD 关联和第三参数。已有非空密钥不会被随后同 ID 的空密钥记录覆盖；提供非空密钥可替换已有记录。

### `addtoken(appId, "token")`

添加应用元数据访问令牌。第一参数是 AppID；第二参数为十进制 uint64 字符串。它不是仓库解密密钥，也不是 AppTicket。

### `setManifestid(depotId, "manifestGid")`

固定某个 DepotID 的清单版本。第二参数为十进制 uint64 字符串；不要改成可能丢失精度的数字。当前内核只使用前两个参数，后续参数忽略，因此第三参数不能用来指定 Build ID。

### 其他已注册函数

| 函数 | 用途 |
| --- | --- |
| `setAppTicket(appId, "hex")` | 写入应用的 AppTicket 十六进制票据数据 |
| `setETicket(appId, "hex")` | 写入应用的 ETicket 十六进制票据数据 |
| `setStat(appId, "SteamID64")` | 指定统计与成就数据使用的 SteamID |
| `setlegacycdkey(appId, "value")` | 设置旧式第三方 CD-Key 值 |
| `forcedenuvo(appId)` | 对漏判的应用手动指定 Denuvo 识别结果 |

票据与 access token 是不同数据；票据函数在 Windows 中使用当前用户的凭据存储。`forcedenuvo` 改变识别结果，不会生成票据。`pinApp` 未在当前内核注册，不应使用。

上述内建函数名称不区分大小写，例如 `setManifestid` 与 `SETMANIFESTID` 等价。自定义 Lua 函数和回调名称仍遵循 Lua 自身的大小写规则。

## HTTP 与清单请求码回调

```lua
http_get("https://example.org/status", { ["Accept"] = "text/plain" })
http_post("https://example.org/query", "request body")
```

`http_get(url [, headers])` 和 `http_post(url, body [, headers])` 成功时返回 `body, status_code` 两个值；请求失败时返回 `nil, error`，第二个返回值是错误字符串。headers 是字符串键值表。这是内核 Lua API，与内容源 JavaScript 的 `ctx.http` 不同。

内核可调用自定义的 `fetch_manifest_code(gid)` 或 `fetch_manifest_code_ex(app_id, depot_id, gid)`。后者同时提供应用、仓库和清单标识。回调返回十进制请求码字符串；返回 `nil` 表示本回调没有可用结果。请求码、Manifest GID 与仓库密钥互不相同。自定义回调名称须完全一致。

```lua
function fetch_manifest_code_ex(app_id, depot_id, gid)
  -- 在此按自己的接口协议获取请求码；没有结果时交由后续流程。
  return nil
end
```

## 文件加载与编辑器分析

默认配置目录是 `<Steam>/config/lua`；额外目录由 `opensteamtool.toml` 的 `[lua] paths` 配置。内核读取目录直属的 `.lua` 文件，不递归查找子目录；文件新增、修改、覆盖和删除会触发重载。编辑器保存前会备份原文件，并显示对应的配置校验结果。

内核按逐步累积后可独立执行的代码块运行文件。不要依赖不同顶层代码块之间的 `local` 变量保持作用域；简单配置优先使用上面的字面量写法。运行错误需结合内核日志判断。

结构分析识别顶层字面量形式的 `addappid`、`addtoken`、`setManifestid`，跳过注释、字符串中的伪调用及函数、条件、循环中的动态逻辑。复杂脚本仍可保存在文本中，但预览不等同于运行结果。分析结果不能证明账号拥有内容、接口可用或文件一定可下载。

## 参考

- [Steamworks：DLC](https://partner.steamgames.com/doc/store/application/dlc)
- [Steamworks：仓库](https://partner.steamgames.com/doc/store/application/depots)
- [Lua 基础概念参考](https://3a.lol/t/topic/2961)：用于辅助理解配置；函数参数与执行行为以当前内核源码为准。
- [OpenSteamTool 上游项目](https://github.com/OpenSteam001/OpenSteamTool)：不同分支支持的函数可能不同，以当前安装内核为准。
