# 7-Zip command-line runtime

- Version: 26.06, Windows x64.
- Author: Igor Pavlov.
- Official downloads and source code: <https://www.7-zip.org/download.html>.
- Binary distribution: <https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.exe>.
- Distribution SHA-256: `9b697f65ecc2d9b0152f5ee96d72dde522a7827690349d9307935dacf40f42ec`.

`7z.exe`, `7z.dll`, `License.txt` and `readme.txt` are unmodified files
extracted from that official distribution. `LGPL-2.1.txt` contains the full
GNU Lesser General Public License, version 2.1. The original license also
includes the applicable BSD notices and unRAR decompression restriction.

FlSteamLua invokes the command-line executable as a separate process to list
and extract patch archives. The executable, engine and these notices are
installed together under `data/tools/7zip`; no system installation is required.

| File | SHA-256 |
| --- | --- |
| `7z.exe` | `dc0493429fe28136fcb177a0e77c9875cbb3b0bff5f2f8eeba4df302e98cef76` |
| `7z.dll` | `500db9eb17f3c21b729ba41dd02ecfe1823da05028c7e4ba129084cc74cc364e` |
| `License.txt` | `519ac0a4bded9c18ea02e0afb71f663d8c47373bd9facd3ac96a79f51d77765d` |
