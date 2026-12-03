# Steam Cloud 760 helper

`cloud760_tool.exe` is an internal Windows x64 worker shipped with FlSteamLua.
It is built from this directory without another CloudRedirect checkout. Plugin
releases contain only `cloud_redirect.dll` and its SHA256 file.

Source was adapted from the locally extended CloudRedirect project, based on
upstream commit `d00e36704873ac580c18b326eadd5a3a35bacfc1`. The original
CloudRedirect MIT license is retained in `LICENSE`. `cloud760_tool.cpp`,
`steam760_cleanup.*`, `json.*`, and the cleanup regression are MIT licensed;
FlSteamLua's license applies to integration code outside those files.

The application's `cloud_sync_worker.exe` starts this helper directly and owns
its Windows Job, timeout and exit cleanup. No CloudRedirect DLL is loaded for
these management requests.
The helper accepts only `--steam-path`, `--request-file`, and `--result-file`.
It strictly parses the request before loading Steam, creates a connection bound
to AppID 760, verifies that AppID and the signed-in Steam user, and performs
`list`, `quota`, `delete`, `clear-game`, or `clear-all`.
Management deletion requests include the `account_id` from the displayed
inventory. A changed Steam account rejects the operation before enumeration or
deletion begins.

The management helper also implements `storage-list`, `storage-read`,
`storage-write`, `storage-exists` and `storage-delete` for direct metadata file
management. CloudRedirect's provider and game synchronization use the DLL's own
Steam and HTTP implementation. Logical `<accountId>/<appId>/<file>` paths map to
`cr/<accountId>/<appId>/<file>` and reject another signed-in account's ID.
Game saves remain under `st/<AppID>/`. Read/write requests carry an absolute
`local_file` payload path instead of encoding binary data into JSON; files may
be up to 64 MiB. Writes are read back and compared, and disabled account/app
Cloud settings fail the operation.

Cloud requests use `ISteamUnifiedMessages001` through the signed-in Steam
client. Quota and inventory come from `Cloud.ClientGetAppQuotaUsage` and
`Cloud.GetAppFileChangelist`. Uploads request a server URL, transfer the payload
over HTTP, check `Cloud.CommitHTTPUpload`'s `file_committed` result, then download
the server copy and compare its contents. Downloads verify wire size, unpack
Steam's single-entry `z` ZIP wrapper when the response marks compressed content,
then verify the raw size and SHA-1. Game saves that are themselves ZIP archives
remain unchanged. Encrypted server payloads return an explicit unsupported error.

Game-scoped requests match exactly `st/<AppID>/`. `clear-all` includes every
file reported in the server's 760 inventory. Successful deletions require a
successful `Cloud.Delete` response and confirmation that the filename is absent
from the server inventory. Per-file failures retain completed deletion results.
Steam diagnostic output is separate from the dedicated JSON result file.

Build and run offline tests:

```powershell
cmake -S native/cloud760_tool -B build/cloud760_tool -A x64 -DCLOUD760_BUILD_TESTS=ON
cmake --build build/cloud760_tool --config Release
ctest --test-dir build/cloud760_tool -C Release --output-on-failure
```

The equivalent repository script is `python scripts/test-cloud760-native.py`.
Its scenarios cover management without any plugin, helper timeout and worker
exit cleanup, Unicode/space paths, separate installation directories and JSON
result transport. Test executables are not installed with the application.
The storage protocol fixture exercises the real helper with a temporary
`steamclient64.dll` ABI fixture, separate cache/server directories, and a local
HTTP server. It covers the server quota above 32 bits, a fresh empty cache,
upload commit failures, HTTP failures, and download hash verification. Supplying
`--plugin` also verifies that the actual DLL's `list-all-stats steam760` command
reads metadata written through the helper; it never connects to real Steam.

To verify metadata interoperability against a separately built plugin, supply
that DLL explicitly; the default build never depends on an adjacent checkout:

```powershell
python scripts/test-cloud760-native.py --plugin D:\artifacts\cloud_redirect.dll
```

The optional test uses the DLL's statistics CLI independently of helper process
management. The default worker tests launch a fake Steam process and sleeping
helper, then terminate or time out the worker and confirm its Job reclaims the
helper, without connecting to Steam or touching cloud files.
