# Steam 扩展

在 FlSteamLua 打开「设置 → Steam 扩展」，选择安装到 Steam 或浏览器。Steam 安装会登记扩展和 Native Messaging 宿主。页面底部的本机测试可检查宿主能否启动 Portal 2 的导入预览，但不验证 Steam 是否会调用该宿主。

Windows 安装包还支持可选的 `flsteamlua://` 链接关联。Steam 商店扩展不使用该链接；它向 Native Messaging service worker 发送 AppID，由按需启动的 `store_native_host.exe` 启动或唤醒 FlSteamLua。扩展位于应用目录的 `extensions\steam-store` 文件夹中。

## 在 Steam 客户端中启用

1. 点击「一键安装到 Steam」。应用会把签名 CRX3 部署到当前用户的固定目录，并登记扩展和 Native Messaging 宿主。此步骤不修改 Steam 或入库内核。
2. 打开 Steam 商店，右键任意游戏封面，选择「在新选项卡中打开链接」。
3. 在新标签页的地址栏输入 `chrome://extensions/` 并回车，检查 FlSteamLua 扩展是否出现并启用。若扩展列表尚未刷新，可正常退出并重新启动 Steam。页面上的「已登记」表示扩展登记存在，不代表 Steam 已加载扩展或 Native Messaging 宿主。
4. 刷新游戏详情页，在购买区上方点击 **添加到 FlSteamLua**。扩展通过 `chrome.runtime.sendNativeMessage` 将 AppID 发给本机宿主，不会导航到 `flsteamlua://`。随后在应用内选择内容源、预览并确认导入。

**Steam CEF 是否向扩展开放 Native Messaging、读取此宿主登记并启动进程，尚需在 Steam 客户端内验证。** 设置页的「测试原生唤起」仅直接运行本机宿主，不覆盖 Steam 到扩展 service worker 的调用链。若按钮报告宿主不可用，请检查 Steam 是否加载了新版扩展，并重启 Steam 后重试。

## 在 Chrome 或 Edge 中启用

选择 Chrome 或 Edge，点击「准备并打开浏览器安装」。应用将扩展复制到该浏览器专用的固定用户目录，登记对应 Native Messaging 宿主，复制目录路径并打开扩展管理页。开启「开发者模式」，点击「加载已解压的扩展」，粘贴路径并选择文件夹。然后刷新 Steam 游戏详情页。该路径使用标准 Chrome/Edge Native Messaging；Steam 客户端是否支持仍需单独验证。

扩展尚未上架。普通 Windows Chrome 不允许通过外部登记直接安装本地 CRX，因此浏览器入口提供准备和引导，仍需用户完成加载操作。「文件已准备」不表示浏览器已安装或启用。参见 [Chrome 外部安装说明](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions) 和 [Edge 分发说明](https://learn.microsoft.com/en-us/microsoft-edge/extensions/developer-guide/alternate-distribution-options)。

## 卸载和更新

- Steam：点击「卸载 Steam 扩展」并确认。应用只移除自己登记的扩展和安装文件，Steam 会自动移除扩展；必要时正常重启 Steam。手动加载过的副本需在扩展页另行移除。
- 浏览器：点击「在浏览器中卸载」，在扩展管理页移除 FlSteamLua。多个配置文件需分别处理。之后可点击「清理所选浏览器的扩展文件」，不会删除其他浏览器的文件。
- 更新应用后，在此页重新执行安装。Steam 扩展更新后如未生效可正常重启 Steam；浏览器重新准备文件后，在扩展管理页点击重新加载。

## 构建签名包

Windows CMake 构建会调用 `scripts/build_store_extension.dart`，随安装包提供 `extensions/steam-store.crx` 和身份元数据。Steam 按钮通过 Native Messaging 发送 `{ "appId": N }`；`store_native_host.exe` 验证请求、启动相邻的 `fl_steam_lua.exe --store-import=N`、返回结果并退出。FlSteamLua 主程序与消息宿主均不需要常驻。

签名密钥首次生成后保存在构建用户的 `%LOCALAPPDATA%/FlSteamLua/publishing/store-extension-signing-key.json`，不会进入源码或安装包。发布构建应保存并复用这把密钥，以保持扩展 ID；可用 `FLSTEAMLUA_EXTENSION_KEY` 指定密钥文件。独立构建使用自己的密钥。

扩展内容变更时应提高 `extensions/steam-store/manifest.json` 中的版本号，以便 Steam 识别更新。
