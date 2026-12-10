# Data locations and migration

[中文](DATA_MANAGEMENT.md)

Settings → Data management shows directory sizes, file counts and management actions. This guide describes the unified storage root and file ownership.

## Application directories

The default directory is `%LOCALAPPDATA%/FlSteamLua`. `settings.json` always stays there; its `storageBasePath` selects a unified application-data root, defaulting to the original directory when unset. `AppPaths` resolves storage categories and application-owned tool paths below that root.

| Category | Contents |
| --- | --- |
| `cache` | Covers, subscription metadata and other replaceable caches. |
| `backups` | Lua, save, kernel and other recoverable operation backups. |
| `downloads` | Trainers, patches, updates, generated results and other downloads. |
| `logs` | Application runtime and diagnostic logs. |
| `data` | Content-source configuration, business state, LAN engine state and tool installation records. |

Lua load paths, Steam installations, game directories and external CloudRedirect configuration remain owned by their features; changing the application root does not directly redirect them. Category buttons open the actual directories.

## Moving and clearing data

Changing the root starts a migration task. Services drain relevant work and exclusively copy files before committing the new path. Cancellation or failure preserves original data. Services then resume against the new root; new downloads and tasks cannot continue writing to the old directory during copying.

Clearing cache removes application caches, in-memory key caches, Flutter's image cache and LAN chunk caches. It preserves backups, downloads, settings and game saves. Other categories use their feature-specific previews and confirmations.

## Patch and tool storage

| Location | Contents |
| --- | --- |
| `data/patch-downloads.json` | Source, resource/content version, game binding, digest, size, instructions and archive password. Passwords are ordinary inventory JSON. |
| `downloads/patches/archives` | Immutable content-addressed packages; removing the last inventory reference can delete the file. |
| `<game>/.flsteamlua-patches.json` | Layered installation records, Builds, file digests and backup references. |
| `<game>/<file>.bak` | First original, consumed after successful final restoration and never overwritten by later installation. |
| `backups/patches/<game-directory-id>` | Deployment snapshots, transaction journals and originals referenced by existing installation records. |
| `data/offline-patch/tools` | Independently installed Goldberg and Steamless packages. |
| `data/offline-patch/deployment.json` | Deployment defaults, independent of tool versions. |
| `data/offline-patch/steamless.json` | Manual Steamless options. |
| `<game>/.flsteamlua-offline-patch.json` | Offline deployment locations, managed files and original-existence states. |

Local imports first copy into managed downloads and no longer depend on the original file location. The absolute source path contributes only to a normalized resource-ID hash, not a stored path. Downloads and managed backups use relative references that survive application-root migration; adjacent game `.bak` files remain with the game.

Deleting a downloaded package does not remove installed deployment snapshots or originals. Replacing an offline tool version changes its tool directory, independently of game modification or restoration. See [game patches](GAME_PATCHES.en.md) and [operation backups](BACKUP_RECOVERY.en.md) for workflows.
