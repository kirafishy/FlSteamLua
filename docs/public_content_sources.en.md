# Public website content sources

[中文](public_content_sources.md)

These built-in sources accept AppIDs without API keys. Configure, test and enable/disable them in Content sources. Clicking opens configuration; JavaScript editing is a separate action.

| Source | Capabilities | Download behavior |
| --- | --- | --- |
| [ManifestHub / Trionine](https://manifesthub.trionine.com/) | Lua, manifest files | Reads website Lua indexes and file repositories; downloads selected Depot/version without substituting another version for missing files. |
| [SteamToolsApp](https://steamtoolsapp.com/) | Lua | Confirms indexed games and rejects generic missing-game templates; website access checks may block application requests. |
| [ManiLuaHub](https://maniluahub.com/zh/docs) | Lua | Requires verified entries from the metadata API and rejects unverified placeholders. |

They are separate from API-key-based ManifestHub2. `key.vdf` contains depot keys, not a binary manifest, so Lua-only sources cannot supply manifest files.

Dual-capability sources can import Lua alone. Explicit manifest requests fail when unavailable instead of substituting another version. Original Lua must declare the requested AppID; error pages, access checks and mismatched AppIDs are rejected.

Website availability and coverage change independently. Browser verification is not automatically shared with the application; another source or manual download can be used. Built-in script updates do not overwrite edited, saved custom scripts with the same name. See the [JavaScript source guide](editor_content_source_en.md).
