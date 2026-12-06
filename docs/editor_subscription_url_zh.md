# 密钥订阅动态地址脚本

动态地址脚本用于在每次更新密钥订阅前获取最新下载地址。脚本返回仓库密钥表与应用访问令牌表的两个 HTTPS 地址，随后由应用下载、校验并缓存数据。

本编辑器保存的是当前密钥订阅内的 JavaScript。它使用 `download(ctx)` 入口，但返回格式与独立 JavaScript 内容源不同：这里返回地址，不返回 Lua、压缩包或 `artifacts`。

## 最小示例

假设你的地址服务返回如下 JSON：

```json
{
  "depotKeysUrl": "https://example.org/current/depotkeys.json",
  "tokenKeysUrl": "https://example.org/current/appaccesstokens.json"
}
```

脚本读取该接口并返回地址：

```javascript
async function download(ctx) {
  const response = await ctx.http.get("https://example.org/addresses.json", {
    responseType: "json",
    timeout: 30
  });
  const addresses = response.data;
  if (!addresses || typeof addresses.depotKeysUrl !== "string" ||
      typeof addresses.tokenKeysUrl !== "string") {
    throw new Error("The address service did not return both URLs");
  }
  return {
    depotKeysUrl: addresses.depotKeysUrl,
    tokenKeysUrl: addresses.tokenKeysUrl
  };
}
```

`example.org` 为占位服务，需替换为你的实际接口。若地址来自文本页面，可使用 `responseType: "text"`，解析 `response.text` 后返回相同的两个字段。不要把页面的整段文本直接当成下载地址。

## 入口与返回值

必须声明 `async function download(ctx)`。应用只调用这个入口，不调用 `test`、`authorization` 或 `authorize`。脚本属于已有订阅，不需要 `@id`、`@provides`、`@param` 等独立内容源元数据。

| 返回字段 | 要求 |
| --- | --- |
| `depotKeysUrl` | 仓库密钥表的 HTTPS URL 字符串 |
| `tokenKeysUrl` | 应用访问令牌表的 HTTPS URL 字符串 |

返回值必须是可序列化为 JSON 的对象，并同时包含两个字段。下载地址必须有主机名，不允许 URL 内嵌用户名或密码，也不能带 `#fragment`。宿主下载重定向后的地址同样需要符合这些条件。

地址指向 UTF-8 JSON 文件。后续下载不使用脚本 HTTP 调用中设置的自定义 headers，因此返回的链接必须能够被宿主直接访问。脚本中的 cookie、Authorization 等不会自动传给这两次下载。

发生错误时使用 `throw new Error("简短原因")`。这里没有独立内容源的 `{error, errorKind}` 返回协议，返回这样的对象会因缺少地址字段而失败。

## 可用上下文

| 字段或 API | 当前动态地址流程中的行为 |
| --- | --- |
| `ctx.params` | 空对象 `{}`；不提供 AppID、订阅名称、旧地址或用户参数 |
| `ctx.http.get(url, options)` | 异步 GET，经宿主发起请求 |
| `ctx.http.post(url, options)` | 异步 POST，正文放在 `options.body` |
| `ctx.log(message)` | 写入本次更新任务日志；不要输出密钥、token 或私密 URL |
| `ctx.now` | 本次调用的 Unix 毫秒时间戳 |
| `ctx.locale` | 当前调用未传入界面语言，运行器默认值为 `en` |
| `ctx.session`、`ctx.input` | 初始为空对象；此流程不保存返回的 session，也不提供授权表单输入 |
| `ctx.crypto` | 通用异步加密辅助函数 |

可使用 JavaScript 的 `JSON`、`URL`、`TextEncoder`、`TextDecoder`、`atob`、`btoa`。脚本不提供 Node.js 文件系统或浏览器 DOM。每次更新重新执行脚本，不能依靠上次调用的内存状态。

## HTTP 用法

HTTP 支持 `http` 和 `https`，但最终返回的订阅下载地址必须为 `https`。选项包括字符串值的 `headers`、`responseType`、`timeout`（秒）、`maxBytes`、`allowNonSuccess`；POST 另支持 `body` 与 `contentType`。

默认返回文本；`responseType: "json"` 在 `response.data` 提供解析结果，`"base64"` 在 `response.base64` 提供二进制内容。通用响应还包含 `status`、`ok`、`url`、`headers`、`contentType`、`text`。

非 2xx 响应默认抛错。若需要检查状态码后自行处理，设置 `allowNonSuccess: true` 并检查 `response.ok`。请求默认超时 60 秒，可设为 1–300 秒；单次脚本 HTTP 响应上限 128 MiB。

`ctx.crypto` 提供 `randomHex`、`sha256`、`hmacSha256`、`verifyEd25519`、`encryptChaCha20Poly1305` 和 `decryptChaCha20Poly1305`，均需 `await`。普通地址解析不需要使用这些函数。

## 下载数据格式

两份文件分别是顶层 JSON 键值表，值必须是字符串，不能包在 `data` 数组或对象里。

| 文件 | JSON 字段名 | JSON 值 |
| --- | --- | --- |
| 仓库密钥表 | 十进制 DepotID 字符串 | 对应仓库的 64 位十六进制密钥 |
| 应用令牌表 | 十进制 AppID 字符串 | 建议使用十进制 uint64 access token 字符串 |

例如结构为 `{"100010": "<该仓库的64位十六进制密钥>"}` 和 `{"100000": "<该应用的十进制访问令牌>"}`。尖括号内容是类型占位，不是可导入的数据。密钥按 **DepotID** 匹配，access token 按 **AppID** 匹配；DLC AppID 不能普遍作为 DepotID 使用。

下载后会去除值两端的空白，将仓库密钥统一为小写。应用令牌支持 1–20 位十进制字符串（可带一个前导 `+`），以及恰好 16 或 64 字符的十六进制字符串，最终数值必须在 uint64 范围内，并统一保存为十进制字符串。1–20 位纯数字优先按十进制解释；建议来源始终使用十进制令牌，避免进制歧义。

单条记录的 ID、值类型、密钥格式或令牌数值无效时，应用会跳过该条并在完成摘要中显示数量。JSON 结构错误、不同字段归一化到同一个 ID，或任一表没有有效数据时，整次更新仍会失败并保留原缓存。完成摘要按该来源上次成功保存的数据分别统计总数、新增、移除和值变更数；首次更新按空表比较。每份订阅数据下载上限为 256 MiB。本地已保存缓存仍采用严格校验，不会静默跳过损坏记录。

## 保存与运行

在脚本页保存后，还需保存外层订阅配置。保存只是记录脚本文本；实际地址解析发生在手动更新或到期自动更新时。普通读取已有缓存不会重新执行脚本。

动态脚本失败时，如果当前订阅已保存完整的两个下载地址，应用会沿用这些地址尝试更新，并在任务日志中记录；没有完整保存地址时直接报错。成功下载并校验后会保存本次地址与更新时间。

运行器默认总超时 5 分钟，QuickJS 执行时限 5000 ms，堆上限 256 MiB。使用 `await ctx.http...`，避免同步等待和无限循环。日志应保留错误原因和 HTTP 状态，不包含实际密钥或令牌。
