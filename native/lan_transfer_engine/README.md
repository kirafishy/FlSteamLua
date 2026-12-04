# LAN transfer engine

Standalone Windows x64 Go process for FlSteamLua LAN transfers. Flutter starts
it with `--data-dir <directory>` and controls it through newline-delimited
JSON-RPC on stdin/stdout. Engine logs use stderr.

The engine owns device discovery, mutual TLS identity, transfer plans, chunk
scheduling, staging, resumable state, and installation. It does not implement
Steam's private LAN transfer protocol.

The receiving app confirms the destination Steam library for every transfer,
including transfers from trusted devices. Chunks are verified and written into
same-volume staging during the download; file progress reports those prepared
bytes. Publishing the game and its app manifest waits for Steam to exit on the
receiving device. Transfers can be cancelled during that wait.

One send batch shares an immutable plan and bounded block preparation while
each recipient has a separate TLS connection, approval, resume bitmap and
result. Up to four accepted recipients send data concurrently; additional
recipients queue. Raw-byte credit is bounded to 16 MiB per recipient and
64 MiB globally, with a separate 64 MiB shared packet cache. Idle packets can
be reused only after the final reader releases them.

The wire protocol is `flsteamlua-lan/8`. Both ends need the matching app and
engine. Optional LZ4 block compression is disabled by default; the receiver
validates decoded size against the content plan before verifying its hash.
Receipt ends the sender's task, while installation remains a receiver task.
Preparation uses the installed ACF depot set before any Lua manifest pins and
only reads metadata and file structure, not game-file bodies. Size-different
official files are listed as patch candidates; selected candidates and optional
attachments are hashed after sending starts. Same-size official files initially
use manifest block hashes. If the receiver finds a mismatch, it sends a
file-level rehash request followed by the matching chunk's negative acknowledgment;
the sender stops new chunks, drains in-flight acknowledgments, hashes only the
requested file, sends a revised plan and resumes from the new bitmap. Ordinary
negative acknowledgments remain transfer errors. The receiver
verifies each revised chunk and file before acknowledging receipt. Original
depot manifest attachments remain unchanged.
See [the product documentation](../../docs/LAN_TRANSFER.md) for IPC commands,
resource limits and transfer statistics.

Build and test:

```powershell
go test ./...
go build -trimpath -ldflags "-s -w -H=windowsgui" `
  -o ..\..\build\windows\x64\runner\Release\lan_transfer_engine.exe `
  .\cmd\lan_transfer_engine
```

The release script performs the same build and packages the executable beside
`fl_steam_lua.exe`.
