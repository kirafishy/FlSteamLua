# Data Management

The Settings page opens a shared data-management page that reports the size and
file count of each application-owned directory:

- `cache`: cover images, key-subscription metadata and other disposable files.
- `backups`: Lua, cloud-save, kernel and other recoverable backups.
- `downloads`: downloaded trainers, online fixes, updates and generated files.
- `logs`: diagnostic and runtime logs.
- `data`: application state, including content-source configuration and the LAN
  transfer engine state.

The cache, backups, downloads and logs locations can be changed independently.
Existing contents are copied first and the old directory is removed only after
the copy succeeds. The data directory remains alongside the application state so
the running LAN engine keeps one stable data location. Lua continues to be
managed from Steam and game files.

Location overrides are stored in `settings.json` under `storageLocations`.
`AppPaths` resolves the first path segment against those overrides, so existing
services continue to use relative paths such as `backups/cloud` or
`cache/covers` without business-specific branching.

Clearing the cache removes the configured cache directory, key-cache memory,
Flutter's image cache and LAN transfer chunk caches. Backups, downloads,
settings and save data are retained.

## Game patch storage

Download inventory, downloaded content and installed recovery data are stored
separately:

| Location | Contents and lifetime |
| --- | --- |
| `data/patch-downloads.json` | Source, stable resource ID, content-version ID, optional game binding, SHA-256, size, instructions, password and managed relative archive path. |
| `downloads/patches/archives/` | Immutable content-addressed packages and configuration scripts. Identical content can share one file; removing its last inventory reference deletes that download. |
| `<game>/.flsteamlua-patches.json` | Installed resources, game Builds, layer order, file identities and digests, and relative original-backup/deployment-snapshot references. |
| `backups/patches/<game-directory-id>/originals/` | Original bytes shared by installed layers until no installation needs them. |
| `backups/patches/<game-directory-id>/deployments/` | Checksummed copies of the bytes actually deployed by each installation. Uninstall replays these snapshots rather than extracting a downloaded archive. |
| `backups/patches/<game-directory-id>/transactions/` | Undo bytes and journals used for explicit recovery or pending committed cleanup. |

Importing a local file copies it into managed downloads before registration.
The inventory does not retain the original absolute import path: its normalized,
case-insensitive value contributes only to a hashed resource identity. Moving
that original file does not break the managed package. Importing a changed file
from the same original path creates a new content version of that resource;
importing a same-named file from another path creates a separate resource.

The local patch page accepts multiple files from the import picker or a desktop
drop. It imports them in order and binds them to the game's page when a game is
selected. A covered library page stops accepting drops while the patch page is
open. Importing registers the packages; installation remains a separate action.

An installed package containing `OnlineFix.ini` exposes a configuration action,
including packages imported locally. Its grouped editor preserves other INI
fields and comments. The language override has an independent switch: disabling
it comments the selected value, and enabling it restores that value. The language
menu includes `schinese` and `tchinese`, with manual code entry also available.

OnlineFix imports retain their source URL, original instructions and the source's
archive password in inventory metadata. This metadata is ordinary JSON, not a
credential vault. New OnlineFix downloads are pending explicit game binding.
Unsupported package formats remain manageable downloads; a successful download
does not establish that a package can be installed.

Archive paths resolve through the current downloads location. Original backups
and deployment snapshots resolve through the current backups location, so moving
those storage categories preserves their relative references. Deleting a
download through the patch page does not remove installed snapshots or original
backups. Deleting backup files manually can make uninstall or recovery fail;
missing or altered snapshots are reported before the affected restore writes.

Recovery is an explicit game operation, not a side effect of reading the installed
list. Keep failed recovery journals and backups until recovery succeeds. A
successful manifest replacement commits an operation; a later cleanup failure
retains committed game state and leaves work for the next recovery pass.

## Goldberg cache and deployment

`cache/goldberg/objects/<archive-sha256>/` holds validated x86/x64 DLLs from an
immutable release package. `cache/goldberg/current.json` selects the release tag
and content digest for future deployment. Updating this pointer does not replace
DLLs already installed in a game. The installed version is recorded with that
game's patch installation, separately from the cached version.

Clearing cache removes these Goldberg objects and their current pointer. Existing
deployments and their uninstall snapshots remain under the game manifest and
backups; a future deployment requires another cache download. Configuration lives
in `steam_settings` beside the selected game API DLL directory, including nested
directories, and is managed as a separate installation resource. Uninstalling
the Goldberg DLL deployment preserves that configuration and game saves;
configuration restoration is a separate previewed action.
