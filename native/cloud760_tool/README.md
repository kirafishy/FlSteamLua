# Steam Cloud 760 helper

`cloud760_tool.exe` is an internal Windows x64 worker shipped with FlSteamLua.
It is built from this directory without another CloudRedirect checkout. Plugin
releases contain only `cloud_redirect.dll` and its SHA256 file.

Source was adapted from the locally extended CloudRedirect project, based on
upstream commit `d00e36704873ac580c18b326eadd5a3a35bacfc1`. The original
CloudRedirect MIT license is retained in `LICENSE`. `cloud760_tool.cpp`,
`steam760_cleanup.*`, `json.*`, and the cleanup regression are MIT licensed;
FlSteamLua's license applies to integration code outside those files.

The DLL API version 2 accepts an explicit helper path and starts this process.
The helper accepts only `--steam-path`, `--request-file`, and `--result-file`.
It strictly parses the request before loading Steam, creates a connection bound
to AppID 760, verifies that AppID and the signed-in Steam user, and performs
`list`, `quota`, `delete`, `clear-game`, or `clear-all`.

The current helper also implements `storage-list`, `storage-read`,
`storage-write`, `storage-exists` and `storage-delete` for the DLL's 760 metadata
provider. Logical `<accountId>/<appId>/<file>` paths map to
`cr/<accountId>/<appId>/<file>` and reject another signed-in account's ID.
Game saves remain under `st/<AppID>/`. Read/write requests carry an absolute
`local_file` payload path instead of encoding binary data into JSON; files may
be up to 64 MiB. Writes are read back and compared, and disabled account/app
Cloud settings fail the operation. Server delivery is managed by Steam.

Game-scoped requests match exactly `st/<AppID>/`. `clear-all` includes every
file reported in Steam's known 760 inventory. A successful native delete means
accepted, without confirming permanent removal from the server. Steam
diagnostic output is separate from the dedicated JSON result file.

Build and run offline tests:

```powershell
cmake -S native/cloud760_tool -B build/cloud760_tool -A x64 -DCLOUD760_BUILD_TESTS=ON
cmake --build build/cloud760_tool --config Release
ctest --test-dir build/cloud760_tool -C Release --output-on-failure
```

The equivalent repository script is `python scripts/test-cloud760-native.py`.
Its product scenarios cover the upstream DLL without 760 management and the
current modified DLL with the complete API-v2 interface. A separate
missing-export fixture checks rejection of a broken current contract. The tests
also cover Unicode/space paths, independent installation directories and JSON
result transport. Test executables are not installed with the application.
The storage protocol fixture exercises the real helper with a temporary
`steamclient64.dll` ABI fixture and an isolated local backing directory. Supplying
`--plugin` also verifies that the actual DLL's `list-all-stats steam760` command
reads metadata written through the helper; it never connects to real Steam.

To verify process ownership against a separately built API-v2 plugin, supply
that DLL explicitly; the default build never depends on an adjacent checkout:

```powershell
python scripts/test-cloud760-native.py --plugin D:\artifacts\cloud_redirect.dll
```

This optional smoke copies the DLL into a temporary directory, launches a fake
Steam process and a sleeping helper, then terminates the worker and checks that
the DLL's Windows Job also terminates the helper. It establishes process teardown
without connecting to Steam or touching cloud files.
