# Steam store extension

[中文](STEAM_STORE_EXTENSION.md)

Settings → Steam extension provides Steam, Chrome and Edge installation entries. The extension sends an AppID from a Steam product page through `store_native_host.exe`, starting or waking FlSteamLua and opening a content-source import preview.

## Enabling in Steam

1. Install to Steam to deploy a signed CRX3 and register the extension and Native Messaging host.
2. Right-click a game cover in the Steam store and open it in a new tab.
3. Enter `chrome://extensions/`, check that the extension is present and enabled, and restart Steam normally if the list has not refreshed.
4. Refresh the product page and click Add to FlSteamLua above the purchase area, then select a source, preview and confirm in the application.

Steam's CEF environment must support extension Native Messaging and host registration. Registration status establishes local registration; Steam controls loading and invocation. The local launch test calls the host directly and does not cover CEF. If unavailable, check extension version/loading or use Chrome/Edge.

## Enabling in Chrome or Edge

Choose the browser and prepare installation. The application copies files into its user directory, registers the host, copies the path and opens extension management. Enable Developer mode, load the unpacked extension from that directory, then refresh the Steam product page.

Ordinary Chrome does not automatically install a local CRX through external registration, so manual loading is required. Browsers and profiles are managed independently; prepared files do not establish activation. See [Chrome](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions) and [Edge](https://learn.microsoft.com/en-us/microsoft-edge/extensions/developer-guide/alternate-distribution-options) distribution requirements.

## Removal and updates

Steam removal deletes application registration and files, with a restart if needed. Manually loaded copies need separate removal. Browser removal uses extension management, followed by optional cleanup for the selected browser without affecting others.

After application updates, prepare or install the extension again. Restart Steam if it has not refreshed; reload browsers through extension management. The optional `flsteamlua://` association is separate; the store extension uses Native Messaging rather than protocol navigation.

## Build and host interface

Windows CMake invokes `scripts/build_store_extension.dart`, distributing `extensions/steam-store.crx` and identity metadata. The host validates `{ "appId": N }`, launches adjacent `fl_steam_lua.exe --store-import=N`, returns results and exits. Neither host nor application needs to remain resident.

Signing keys live at the build user's `%LOCALAPPDATA%/FlSteamLua/publishing/store-extension-signing-key.json`, outside source and installation packages. Reuse the key for releases to retain the extension ID, or select a file through `FLSTEAMLUA_EXTENSION_KEY`. Update `extensions/steam-store/manifest.json` when extension contents change.
