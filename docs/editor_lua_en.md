# Lua configuration development guide

This guide describes the maintained OpenSteamTool fork used by FlSteamLua. The Lua editor changes configuration files. Structure analysis reads recognizable statements without executing the script.

## Identify the values first

| Value | Meaning | Configuration |
| --- | --- | --- |
| AppID | An application, such as a game or DLC | `addappid`, `addtoken` |
| DepotID | A repository containing files | Keyed `addappid`, `setManifestid` |
| Manifest GID | One file-list version of a depot | Second argument of `setManifestid` |
| Build ID | An application build identifier | Cannot replace a Manifest GID |
| Depot key | A depot file-decryption key | Third argument of `addappid` |
| App access token | Access to application metadata, indexed by AppID | `addtoken` |
| AppTicket / ETicket | Application ticket data | `setAppTicket` / `setETicket` |

AppIDs and DepotIDs are not interchangeable. DLC may use files already delivered with the base game or have separate depots. Use SteamCMD depot relationships and actual manifests to distinguish them: an empty placeholder containing only `dlcappid` does not establish a separate downloadable depot. Match depot keys by DepotID and access tokens by AppID.

## Minimal configuration

```lua
-- Example identifiers only; replace with the actual game and DLC AppIDs.
addappid(100000)
addappid(100001)

-- When a separate depot needs a key, use its actual DepotID and key.
-- addappid(100010, 1, "<64 hexadecimal characters for this DepotID>")

-- Configure a metadata access token by AppID when required.
-- addtoken(100000, "<decimal uint64 access token>")

-- Keep a pinned depot Manifest GID as a string.
-- setManifestid(100010, "<decimal uint64 Manifest GID>")
```

Lines containing angle-bracket placeholders are comments, not usable credentials. Each depot has its own key. Do not assume that a DLC AppID is also its DepotID.

## Kernel functions

### `addappid(id [, flag [, key]])`

The first argument is an integer in the uint32 range; use valid positive IDs in real configurations. An ID alone adds an application or depot record. The third argument supplies a depot key. The current kernel accepts a key only when its length is exactly 64 characters; supply the actual 64-character hexadecimal depot key.

The maintained kernel **does not read the second argument**. A value of `0` or `1` does not identify the first argument as an AppID or DepotID and does not control key acceptance. FlSteamLua usually writes `1` for keyed entries. Determine the role from SteamCMD relationships and the third argument. A later empty-key entry does not replace a nonempty key for the same ID; a nonempty key can replace an existing entry.

### `addtoken(appId, "token")`

Adds an application metadata access token. The first argument is an AppID and the second is a decimal uint64 string. This value is neither a depot decryption key nor an AppTicket.

### `setManifestid(depotId, "manifestGid")`

Pins the manifest version of a DepotID. The second argument is a decimal uint64 string; converting it to an imprecise number can change the ID. The current kernel uses only the first two arguments and ignores additional arguments. A third argument does not specify a Build ID.

### Other registered functions

| Function | Purpose |
| --- | --- |
| `setAppTicket(appId, "hex")` | Stores hexadecimal AppTicket data for an application |
| `setETicket(appId, "hex")` | Stores hexadecimal ETicket data for an application |
| `setStat(appId, "SteamID64")` | Selects the SteamID used for statistics and achievement data |
| `setlegacycdkey(appId, "value")` | Sets a legacy third-party CD-key value |
| `forcedenuvo(appId)` | Manually overrides Denuvo detection for a missed application |

Tickets differ from app access tokens. On Windows, ticket functions use the current user's credential store. `forcedenuvo` changes detection; it does not generate tickets. `pinApp` is not registered in the current kernel and should not be used.

These built-in names are case-insensitive: `setManifestid` and `SETMANIFESTID` are equivalent. User-defined Lua functions and callbacks still follow Lua's normal case-sensitive lookup.

## HTTP and manifest request-code callbacks

```lua
http_get("https://example.org/status", { ["Accept"] = "text/plain" })
http_post("https://example.org/query", "request body")
```

`http_get(url [, headers])` and `http_post(url, body [, headers])` return `body, status_code` on success. A failed request returns `nil, error`, with an error string as the second value. Headers are a string-key/string-value table. These kernel Lua functions differ from the JavaScript content-source `ctx.http` API.

The kernel can call a user-defined `fetch_manifest_code(gid)` or `fetch_manifest_code_ex(app_id, depot_id, gid)`. The latter also receives the application and depot IDs. Return a decimal request-code string, or `nil` when the callback has no result. A request code, Manifest GID and depot key are different values. Callback names must match exactly.

```lua
function fetch_manifest_code_ex(app_id, depot_id, gid)
  -- Resolve a request code using your own protocol, or defer without a result.
  return nil
end
```

## File loading and editor analysis

The default directory is `<Steam>/config/lua`. Additional directories are configured through `[lua] paths` in `opensteamtool.toml`. The kernel reads direct `.lua` files without traversing subdirectories. Adding, editing, replacing or deleting files triggers reload. The editor backs up the previous file before saving and reports the resulting configuration validation.

The kernel executes accumulated code as independently complete chunks become available. Do not rely on top-level `local` variables remaining in scope across separately executed chunks. Prefer literal statements for simple configurations. Inspect kernel logs for execution errors.

Structure analysis recognizes top-level literal `addappid`, `addtoken` and `setManifestid` calls. It skips comments, call-like text inside strings and dynamic logic inside functions, conditions and loops. More complex code stays in the text, but the preview is not its execution result. Analysis cannot establish account ownership, service availability or download success.

## References

- [Steamworks: Downloadable Content](https://partner.steamgames.com/doc/store/application/dlc)
- [Steamworks: Depots](https://partner.steamgames.com/doc/store/application/depots)
- [Lua configuration background](https://3a.lol/t/topic/2961): a supplementary concept reference; the current kernel source defines function arguments and execution behavior.
- [OpenSteamTool upstream](https://github.com/OpenSteam001/OpenSteamTool): available functions vary by fork; follow the installed kernel.
