# Steam 商店扩展

[English](STEAM_STORE_EXTENSION.en.md)

在“设置 → Steam 扩展”选择 Steam、Chrome 或 Edge 安装入口。扩展从 Steam 商品页发送 AppID，通过 `store_native_host.exe` 启动或唤醒 FlSteamLua，再打开内容源导入预览。

## 在 Steam 中启用

1. 点击“一键安装到 Steam”，部署签名 CRX3 并登记扩展与 Native Messaging 宿主。
2. 在 Steam 商店右键游戏封面，选择在新标签页打开。
3. 地址栏进入 `chrome://extensions/`，检查扩展存在并启用；未刷新时正常重启 Steam。
4. 刷新商品页，点击购买区上方“添加到 FlSteamLua”，在应用内选择来源、预览并确认。

Steam 的 CEF 环境需要提供扩展 Native Messaging 并允许宿主登记。登记状态表示本机登记存在；加载和调用由 Steam 决定。设置页本机唤起测试直接调用宿主，不覆盖 CEF 调用链。宿主不可用时检查扩展版本与加载状态，也可使用 Chrome/Edge 路径。

## 在 Chrome 或 Edge 中启用

选择浏览器并点击“准备并打开浏览器安装”。应用复制文件到对应用户目录、登记宿主、复制目录路径并打开扩展管理页。开启开发者模式，选择“加载已解压的扩展”及该目录，再刷新 Steam 商品页。

普通 Chrome 不允许通过外部登记自动安装本地 CRX，所以仍需完成上述加载。各浏览器与配置文件独立管理；准备文件不表示已经启用。分发要求见 [Chrome](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions) 和 [Edge](https://learn.microsoft.com/en-us/microsoft-edge/extensions/developer-guide/alternate-distribution-options)。

## 卸载与更新

Steam 卸载移除应用登记和文件，必要时重启 Steam；手动加载的副本需在扩展页单独移除。浏览器卸载在管理页移除扩展，再按需清理所选浏览器文件，不影响其他浏览器。

更新应用后重新准备或安装扩展。Steam 未刷新时重启，浏览器在管理页重新加载。可选 `flsteamlua://` 关联独立于扩展；商店扩展使用 Native Messaging 而非协议导航。

## 构建与宿主接口

Windows CMake 调用 `scripts/build_store_extension.dart`，分发 `extensions/steam-store.crx` 和身份元数据。宿主验证 `{ "appId": N }`，启动相邻 `fl_steam_lua.exe --store-import=N`，返回结果并退出；主程序和宿主无需常驻。

签名密钥位于构建用户 `%LOCALAPPDATA%/FlSteamLua/publishing/store-extension-signing-key.json`，不进入源码或安装包。发布复用密钥以保持扩展 ID，也可通过 `FLSTEAMLUA_EXTENSION_KEY` 指定文件。扩展内容变更时同步更新 `extensions/steam-store/manifest.json` 版本。
