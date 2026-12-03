# Cloud saves

FlSteamLua manages CloudRedirect installation, storage profiles, credentials and
explicit save operations. CloudRedirect remains a separate native plugin that
performs automatic game synchronization inside Steam.

## Browsing saves

The cloud-save page lists the games and accounts in the storage currently being
browsed. The storage profile determines whether those saves reside in a folder,
a cloud provider or Steam 760. Search and account filtering apply to that list;
there is no additional local/remote location mode. Browsing a profile does not
activate it for automatic synchronization.

The storage status row includes the last check time. App-bar actions are grouped
by purpose, including direct access to plugin management. Save rows show the
game's cached cover using the same image source as the library.

Returning to the page reuses the current session's inventory for an unchanged
storage and account. Manual refresh requests a new inventory; storage changes
and save operations refresh the affected data. Plugin release information is
also reused during automatic page loads, so changing a local plugin setting
does not query the release repository. Refresh and repository changes explicitly
request release information; a failed automatic check is retried manually.

Ordinary cloud profiles do not include files from the configured folder storage.
Plugin relay caches remain attached to the active synchronization target. Game
details display a matching cache separately from its storage copy. The
maintenance menu's **Plugin relay cache** entry also lists cache-only games and
allows their existing file, backup, export and deletion operations, including
while browsing another profile.

Steam 760 is a CloudRedirect provider. Its plugin implementation converts native
game files into the common account/game/file namespace and verifies the active
Steam account. FlSteamLua consumes this logical list through a generic native
provider bridge; it does not translate `st/` paths or implement a separate 760
storage adapter. Screenshots and account metadata remain outside the game list.
Game entries use the same file details, backup, export, deletion and restore
workflows as other providers. Backup targets include the plugin-reported account
identity, so an account change cannot restore to a different user's storage.
The app-bar 760 entry still opens the complete native inventory.

The plugin reports its file layout and whether a running Steam session is
required. Manifest-based pulls and repository copying
are offered only for repository layouts. Native game files use a file layout;
their remote-only operations keep Steam running. A delete result indicates
native acceptance, without confirming permanent server removal.

## Plugin repositories and updates

The default plugin repository is `huanyuejue/CloudRedirect`. The repository form
also offers the Gitee fork `LoyDgIk/CloudRedirect` and accepts custom GitHub or
Gitee repositories. Changing the source refreshes its release information; the
replacement confirmation identifies the selected source and release.

Plugin releases must provide `cloud_redirect.dll` and
`cloud_redirect.dll.sha256`. FlSteamLua verifies SHA256 before replacing the
installed DLL, records its source, tag and hash, and preserves a prior DLL copy.
The same tag in two repositories does not identify the same artifact. Download
caches include repository identity, tag and digest. FlSteamLua writes
`auto_update_dll:false` so the plugin cannot bypass the selected source.

The effective plugin path comes from the active OpenSteamTool core's
`[cloud].library` setting. It can be an absolute path or a path relative to the
core directory. This also works with a dedicated OpenSteamTool installation.

## Built-in 760 helper

Windows installation and update packages carry `cloud_sync_worker.exe` and
`cloud760_tool.exe` beside the application. The helper's MIT notice is installed
at `data/licenses/cloud760_tool/LICENSE`. Its source under
`native/cloud760_tool` builds independently of the CloudRedirect repository.
CloudRedirect's plugin release does not need to contain the helper.

760 management follows this process chain:

```text
FlSteamLua → cloud_sync_worker.exe → cloud760_tool.exe
```

The management worker receives no plugin path and loads no CloudRedirect DLL.
The page remains available without a plugin. The worker receives the helper's
absolute path, so the application and Steam may occupy separate directories,
including paths with spaces or Chinese characters. Request and result JSON
travel through dedicated files. Cancellation, timeout and app shutdown terminate
the owned workers; the worker's Windows Job reclaims its helper when the worker
ends. The installer also closes these processes before replacing or removing the
application.

The client can call CloudRedirect's API and CLI for synchronization and provider
operations. The plugin independently implements game synchronization and does
not start or require the application's helper.

Native CLI workers receive the service's configuration directory through
`CLOUDREDIRECT_CONFIG_DIR`. The DLL requires this override to be absolute. This
keeps isolated test and application configurations separate from the default
Windows roaming directory, and supports Chinese/space paths. Without an override,
the CLI continues to use `%APPDATA%/CloudRedirect`.

Plugin installation, removal, path changes and external DLL changes trigger
another `provider-info steam760` capability probe. Losing support cancels native
plugin session work, while standalone 760 management remains available.
An active `steam760` choice is preserved; switching to another storage is an
explicit action. Replacing the DLL with an incompatible one is blocked until the
active storage is changed.

## 760 file management

Steam must be running and signed in for 760 management. The helper fixes both
Steam process identifiers to AppID 760 and verifies the bound AppID before using
RemoteStorage. This differs from ordinary single-game pulls, which require
Steam to be closed.

The cloud-save app bar opens the 760 file browser when the installed plugin
supports it. The browser provides connection/refresh, shared quota, file details,
search, game filtering, selection, selected deletion, per-game cleanup and full
cleanup. It can open the Steam console and copy a synchronization command.

Files are grouped by their exact `st/<AppID>/` game namespace. Each group shows
the game's cover and name when available, file count and total size. Groups start
collapsed; **View files** reveals the individual paths, details and checkboxes.
Files outside game namespaces remain available in **Other files**. Search also
matches game names and AppIDs. The app bar owns select-all and the selection
count; select-all toggles the currently filtered files and preserves selections
outside the filter. A game-group checkbox selects its displayed files together.

Per-game cleanup matches exactly `st/<AppID>/`; game 12 does not match
`st/123/`. Full cleanup includes all files enumerated for AppID 760, including
screenshots and legacy names. The page reads the server inventory and the
account's 64-bit shared quota directly.

A successful deletion requires a server response and a fresh inventory confirming
that the file is absent. Individual failures remain visible and can be selected
again. Every deletion carries the account that supplied the displayed inventory.

## Achievement and playtime storage

The plugin settings offer two achievement upload formats through
`achievement_sync_mode`. Missing settings use `json`; unsupported values are
rejected. The format applies to the selected storage provider, including folder
storage and AppID 760.

- **JSON (default):** stores achievements and statistics in the account summary,
  without complete achievement definitions.
- **Binary:** stores each game's achievements, statistics and the definitions
  already present on the source computer in `stats.bin`. Definitions absent on
  the source computer cannot be supplied by this mode.

Both formats merge unlocked achievements. Playtime remains in the account JSON
and merges per-device contributions; retrying a device snapshot does not add its
minutes again. Restart Steam to apply the format to future uploads. Downloads
and the statistics browser follow each game's cloud format, independently of
the receiving computer's upload setting. Games that have not uploaded again
remain unchanged; a successful binary upload replaces that game's JSON
achievement records. These records
do not publish statistics to each game's official Steam statistics service.

Each game entry in the account `stats.json` records `achievement_sync_mode` as
`json` or `binary`; a missing marker means JSON. A binary upload replaces that
game's JSON achievement/statistic fields with its format marker while retaining
playtime. Readers require the referenced `stats.bin` when the marker is binary;
a missing or damaged file is an error, not a reason to reuse old JSON achievements.

An unreadable account JSON is treated as empty so the current upload can rebuild
its entries. Other games regain their index entries when they next upload;
existing binary and game-save files are retained.

For AppID 760, game saves retain `st/<AppID>/<filename>`. The account summary
uses `cr/<accountId>/0/stats.json`; binary achievement data uses a per-game
`stats.bin` in the metadata namespace. All use the same Steam Cloud quota.

FlSteamLua records the actual Steam directory as `steam_path` in the plugin
configuration. CloudRedirect owns its Steam connection and transfers within the
DLL. Uploads request a server URL, transfer the bytes, and check the server's
commit result. Metadata writes also download the server copy and compare its
contents. Each operation checks the signed-in account. The bundled helper serves
the manual 760 management page independently of core synchronization.

Steam must be running, signed in, and Cloud enabled for account and AppID 760.
Saving switches applies after Steam restarts. The cloud statistics browser uses
the plugin's native CLI to read this same 760 metadata and separates it from
the local Steam achievement editor. There is no intermediate-development-DLL
compatibility contract or separate metadata version negotiation.

## Local cleanup

The maintenance menu opens SteamTools save contamination repair. Scanning covers
Lua games' local remote directories and groups the results by game, with cover
images, file counts and suspect sizes. Search filters the displayed games; a
global action cleans all scanned suspects after a full preview, or individual
suspects can be selected within a game. Verified backups and restoration are
available. Steam must be closed before modifying or restoring files. Plugin
repositories, plugin caches and external AutoCloud saves are outside this scan.
See [contamination repair](CLOUD_CLEANUP.md) for classification and backup details.

## Cloud statistics

The cloud-save app bar opens an independent cloud statistics browser. It loads
automatically, groups games by account and reuses the library's game-cover
cards. Search matches game names, AppIDs and accounts; the toolbar provides
account filtering, card/list layouts and refresh. Opening a game shows read-only
achievement and statistic segments, total and recent playtime, last-played time
and achievement progress. Loading, query errors and a successful empty result
have distinct states, with retry available after errors or an empty result.

Statistics also support 760. Native game files use the common save-management
workflows, while the separate 760 page exposes the entire AppID inventory and
shared quota.

Cloud statistics call the active plugin's native `list-all-stats` command and
display playtime, achievements and statistics by account and game. These values
are separate from the application's local Steam achievement editor. For 760,
Steam must be running and logged in when the statistics are refreshed.

## Storage migration

The maintenance menu opens a dedicated migration page. Following the original
CloudRedirect migration workflow, source and destination are shown side by side,
with an explicit swap action. Clicking either standalone card opens the shared
side selector, where the current selection is marked and the opposite endpoint
cannot be selected. Closing the selector leaves the choice unchanged. The
source scans automatically on entry or after
changing source. Its game-cover list is grouped by account and supports name,
AppID and account search, individual selection and selecting filtered results.
Account-wide statistics metadata is listed separately alongside the games.
Batch selection follows the Lua library toolbar: the title shows selected and
total counts, and toolbar actions select filtered games or clear the selection.
The separate rightmost check button uses the theme accent and opens the migration
preview. Scan and operation errors use shared feedback and the task center.

Start migration to preview the selected objects, sizes, overwrite conflicts and
content digests in the shared side sheet. Identical content is skipped. Different destination
content requires an overwrite preview and a verified backup before copying.
Each write is read back and verified. Data objects are copied before a game's
tokens, manifest, change number and state; a failed payload prevents publishing
the later metadata for that game.

Migration displays a progress panel with processed-file count, current file,
transferred bytes, average speed and an estimated remaining time. Cancellation
preserves verified completed items, while unfinished items remain retryable.
The result panel retains counts, file errors and conflict-backup paths from every
attempt. Conflict backups reside under `backups/cloud-migration/migration-*`.
Partial failures are shown in the page and task center.
Finishing a copy does not switch the active storage; enabling the destination is
a separate explicit action. Source data stays in place. The migration page
operates on repository profiles; providers with a native file layout keep their
separate save-management operations.

## Provider configuration, family settings and diagnostics

The Google Drive add/edit storage form contains its upload buffer slider
(`24–64 MiB`, default `24 MiB`). Each Google Drive profile retains its own value.
Saving an inactive profile does not change the current plugin configuration;
enabling it projects its buffer into CloudRedirect's `upload_inflight_mb` setting.
The change takes effect after Steam restarts. Increasing the buffer can cause
large save uploads to fail. Other providers do not expose this control.

The form's Cancel button and back action cancel pending authorization, including
browser opening, callback waiting, token exchange and account lookup. Closing the
form also cancels authorization. The loopback listener is released and cancelled
results do not replace the draft or write credentials. Existing unsaved edits
still use the discard confirmation.

The plugin page directly exposes the two family playtime switches, in their own
section. There is no plugin advanced settings popup. Changing these switches
preserves provider settings, upload limits and other configuration, and keeps the
DLL's independent updater disabled. Changes apply after Steam restarts.

The plugin page also provides **Reset local CloudRedirect cache**. Its confirmation
lists the `cloud_redirect/storage`, `blobs` and `saves` directories under the Steam
runtime and, when separate, the active core directory used by native workers.
Steam must be closed before the reset. Clearing includes cache changes that have
not yet been uploaded; the plugin synchronizes again the next time Steam starts.
The reset preserves configuration, credentials, folder-provider repositories,
local statistics, conflict copies and Steam userdata. Linked cache paths or paths
overlapping a configured folder storage are rejected before anything is removed.

The save menu's diagnostic side sheet reads `state.cloudredirect`,
`cn.cloudredirect`, `root_token.cloudredirect` and `file_tokens.cloudredirect`
from the selected save location. It shows their original contents without
rewriting them, skips missing files and limits each read to 16 MiB.

## Development checks

Run the helper and worker offline suite:

```powershell
python scripts/test-cloud760-native.py
```

An optional real DLL can verify statistics interoperability with the helper:

```powershell
python scripts/test-cloud760-native.py --plugin D:\artifacts\cloud_redirect.dll
```

The default suite verifies helper timeout and worker-exit cleanup using a fake
Steam process and sleeping helper, with no plugin installed. The optional DLL
test reads helper-written metadata through the plugin's independent statistics
CLI. Real Steam quota/list reads, remote deletion and recovery on another machine
remain separate acceptance activities.
