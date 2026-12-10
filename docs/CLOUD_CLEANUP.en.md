# SteamTools save contamination repair

[中文](CLOUD_CLEANUP.md)

Cloud-save maintenance provides local repair for files from other games appearing in `remote` after multiple Lua games share AppID 760 cloud storage. Results group by game and account with file counts, candidates and sizes, supporting search and individual selection.

## Scanning and classification

Scanning covers games with their own `addappid` declarations in Steam/kernel `config/stplug-in`, and account `userdata/<account>/<AppID>/remote` directories. AppIDs 7 and 760 are excluded.

| Type | Handling |
| --- | --- |
| Ghost entry | All-zero remotecache SHA, zero size and `syncstate=2`; the entry can be repaired even if the file is absent. |
| Foreign-game candidate | Not tracked by valid remotecache data and carrying an explicit other-AppID directory or encoded prefix. |
| Cross-game same name | Inspection only; a common `save.dat` name does not establish contamination. |
| Validly tracked or unattributed | Retained for inspection, not directly deletable candidates. |
| Unparseable remotecache | Records the skipped path and produces no cleanup items for that account/game; other scans continue. |

Search filters presentation only. Clean-all still targets all scanned candidates with a complete preview. Plugin storage, caches and external AutoCloud saves are excluded; remote 760 files use their independent page.

## Cleanup and restoration

Writes and restoration require Steam closed. Cleanup creates and verifies SHA-256 backups, then rechecks target contents; same-size changes also stop the operation. It deletes only selected files and corresponding remotecache entries, preserving other entries and change numbers.

Backups live under `backups/cloud-cleanup/cleanup-*`. The manifest records original paths, sizes, hashes and time, retaining original files and VDF bytes. Cancellation or partial failure restores this operation's changes from verified backups.

Restore backups previews destinations and validates the complete backup, saves current destination files, then restores the selected version. The original backup remains available. See [upstream records](UPSTREAMS.en.md) for source and MIT notices.
